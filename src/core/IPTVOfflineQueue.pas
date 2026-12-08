unit IPTVOfflineQueue;

interface

uses System.SysUtils, System.Generics.Collections, System.SyncObjs, IPTVOfflineMedia;

type
  TQueueState = (oqQueued, oqRunning, oqPaused, oqComplete, oqFailed, oqCancelled);
  TQueueStatus = record
    ID, SourceKey, ItemKey, Destination, Directory, ExpectedSHA256, Title, ContainerExtension, DetailCode, ContentIdentity: string;
    Kind:TOfflineMediaKind;
    State:TQueueState;
    NeedsAuthorization:Boolean;
    BytesDone, TotalBytes, BytesPerSecond, RemainingSeconds, MaxBytesPerSecond:Int64;
    LastResult:TOfflineResult;
    SegmentsDone,TotalSegments:Integer;
  end;
  IOfflineQueue = interface
    ['{649CA8C4-EFF7-4B3A-9950-570D96678B83}']
    function Enqueue(const Job:TOfflineJob; const Resolve:TFunc<string>;
      const MayContinue:TFunc<Boolean> = nil):string;
    function Snapshot:TArray<TQueueStatus>;
    function Pause(const ID:string):Boolean;
    function Resume(const ID:string):Boolean;
    function Cancel(const ID:string):Boolean;
    procedure PauseScope(const Scope:string);
    function RunNext:Boolean;
    // Restored jobs never persist a URL, callback or authorization. Bind only
    // after the current source/session and its parental policy were verified.
    // Binding leaves jobs paused; Resume is the explicit scheduling action.
    function BindResolver(const SourceKey,ItemKey:string; const Resolve:TFunc<string>;
      Authorized:Boolean; const MayContinue:TFunc<Boolean> = nil;
      const PlaybackOptions:TArray<string> = nil;
      const ExpectedContentIdentity:string = ''):Integer;
    function PersistenceError:string;
  end;
function NewOfflineQueue(const StatePath:string = ''):IOfflineQueue;

implementation

uses System.Hash, System.IOUtils, System.Classes, System.JSON,
  System.RegularExpressions, Winapi.Windows, PlaylistSource;

const
  MaxQueueItems=32;
  MaxQueueBytes=1024*1024;

type
  TEntry = class
    Job:TOfflineJob;
    Resolve:TFunc<string>;
    MayContinue:TFunc<Boolean>;
    Status:TQueueStatus;
    Stop, Cancelled, Revoked:Boolean;
  end;
  TQueue = class(TInterfacedObject,IOfflineQueue)
  private
    FLock:TCriticalSection;
    FItems:TObjectList<TEntry>;
    FRunning:Boolean;
    FStatePath, FPersistenceError:string;
    FStateLease:THandle;
    function Find(const ID:string):TEntry;
    procedure SaveLocked;
    procedure LoadState;
  public
    constructor Create(const StatePath:string);
    destructor Destroy;override;
    function Enqueue(const Job:TOfflineJob;const Resolve:TFunc<string>;
      const MayContinue:TFunc<Boolean> = nil):string;
    function Snapshot:TArray<TQueueStatus>;
    function Pause(const ID:string):Boolean;
    function Resume(const ID:string):Boolean;
    function Cancel(const ID:string):Boolean;
    procedure PauseScope(const Scope:string);
    function RunNext:Boolean;
    function BindResolver(const SourceKey,ItemKey:string; const Resolve:TFunc<string>;
      Authorized:Boolean; const MayContinue:TFunc<Boolean> = nil;
      const PlaybackOptions:TArray<string> = nil;
      const ExpectedContentIdentity:string = ''):Integer;
    function PersistenceError:string;
  end;

function QueueID(const Job:TOfflineJob):string;
begin
  var Identity:=Job.SourceKey+#0+Job.ItemKey+#0+IntToStr(Ord(Job.Kind))+#0+
    LowerCase(IncludeTrailingPathDelimiter(ExpandFileName(Job.Directory)));
  var Ext:=NormalizeOfflineExtension(Job.ContainerExtension);
  if Ext<>'mp4' then Identity:=Identity+#0+Ext;
  Result:=THashSHA2.GetHashString(Identity);
end;

function ValidJob(const Job:TOfflineJob):Boolean;
begin
  Result := (Job.SourceKey<>'') and (Length(Job.SourceKey)<=256) and
    (Job.ItemKey<>'') and (Length(Job.ItemKey)<=2048) and (Length(Job.Title)<=512) and
    (Length(Job.Directory)<=32760) and TPath.IsPathRooted(Job.Directory) and
    (NormalizeOfflineExtension(Job.ContainerExtension)<>'') and (Length(Job.PlaybackOptions)<=8) and
    (Length(Job.ContentIdentity)<=256) and
    (Job.MaxBytesPerSecond>=0) and (Job.MaxBytesPerSecond<=Int64(1024)*1024*1024) and
    ((Job.ExpectedSHA256='') or TRegEx.IsMatch(Job.ExpectedSHA256,'\A[0-9a-fA-F]{64}\z'));
end;

procedure SetIdentity(E:TEntry);
begin
  E.Status.ID := QueueID(E.Job);
  E.Status.SourceKey := E.Job.SourceKey; E.Status.ItemKey := E.Job.ItemKey;
  E.Status.Directory := E.Job.Directory; E.Status.Kind := E.Job.Kind;
  E.Status.ExpectedSHA256 := E.Job.ExpectedSHA256; E.Status.Title := E.Job.Title;
  E.Status.ContainerExtension := NormalizeOfflineExtension(E.Job.ContainerExtension);
  E.Status.MaxBytesPerSecond := E.Job.MaxBytesPerSecond;
  E.Status.ContentIdentity := E.Job.ContentIdentity;
end;

function NewOfflineQueue(const StatePath:string):IOfflineQueue;
begin Result := TQueue.Create(StatePath); end;

constructor TQueue.Create(const StatePath:string);
begin
  inherited Create;
  FStateLease := INVALID_HANDLE_VALUE;
  FLock := TCriticalSection.Create;
  FItems := TObjectList<TEntry>.Create(True);
  if StatePath='' then
    FStatePath := TPath.Combine(IPTVCacheDirectory('offline-queue-v1'),'queue.state')
  else
  begin
    if not TPath.IsPathRooted(StatePath) then
      raise EArgumentException.Create('Absolute queue state path required');
    FStatePath := ExpandFileName(StatePath);
  end;
  try
    TDirectory.CreateDirectory(ExtractFileDir(FStatePath));
    // A second app instance must not overwrite another queue's state. File
    // handles can safely be released on the last reference's worker thread.
    FStateLease := CreateFile(PChar(FStatePath+'.lock'),GENERIC_READ or GENERIC_WRITE,
      FILE_SHARE_READ,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
    if FStateLease=INVALID_HANDLE_VALUE then
      FPersistenceError := 'Queue state is in use or is not writable';
    LoadState;
  except
    FPersistenceError := 'Queue state could not be opened';
  end;
end;

destructor TQueue.Destroy;
begin
  FItems.Free;
  if FStateLease<>INVALID_HANDLE_VALUE then CloseHandle(FStateLease);
  FLock.Free;
  inherited;
end;

function TQueue.Find(const ID:string):TEntry;
begin
  Result := nil;
  for var E in FItems do if E.Status.ID=ID then Exit(E);
end;

procedure TQueue.LoadState;
begin
  if not TFile.Exists(FStatePath) then Exit;
  try
    if TFile.GetSize(FStatePath)>MaxQueueBytes then
      raise EConvertError.Create('Queue size limit');
    var Data := ProtectIPTVData(TFile.ReadAllBytes(FStatePath),False,MaxQueueBytes);
    if Length(Data)=0 then raise EConvertError.Create('Unreadable queue state');
    var Root := TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Data));
    try
      if not (Root is TJSONObject) or
        (Root.GetValue<string>('format','')<>'vlc-offline-queue-1') then
        raise EConvertError.Create('Invalid queue format');
      var Rows := Root.FindValue('jobs');
      if not (Rows is TJSONArray) or (TJSONArray(Rows).Count>MaxQueueItems) then
        raise EConvertError.Create('Invalid queue rows');
      for var Row in TJSONArray(Rows) do
      begin
        if not (Row is TJSONObject) then raise EConvertError.Create('Invalid queue item');
        var Job := Default(TOfflineJob);
        Job.SourceKey := Row.GetValue<string>('source','');
        Job.ItemKey := Row.GetValue<string>('item','');
        Job.Directory := Row.GetValue<string>('directory','');
        Job.ExpectedSHA256 := Row.GetValue<string>('sha256','');
        Job.Title := Row.GetValue<string>('title','');
        Job.ContainerExtension := Row.GetValue<string>('container','mp4');
        Job.ContentIdentity := Row.GetValue<string>('identity','');
        Job.MaxBytesPerSecond := StrToInt64Def(Row.GetValue<string>('bandwidth','0'),0);
        var K := Row.GetValue<Integer>('kind',-1);
        if (K<Ord(Low(TOfflineMediaKind))) or (K>Ord(High(TOfflineMediaKind))) then
          raise EConvertError.Create('Invalid media kind');
        Job.Kind := TOfflineMediaKind(K);
        if not ValidJob(Job) or (Find(QueueID(Job))<>nil) then
          raise EConvertError.Create('Invalid job identity');
        var S := Row.GetValue<Integer>('state',-1);
        if (S<Ord(Low(TQueueState))) or (S>Ord(High(TQueueState))) then
          raise EConvertError.Create('Invalid queue state');
        var E := TEntry.Create;
        try
          E.Job := Job; E.Job.PlaybackOptions := Copy(Job.PlaybackOptions); SetIdentity(E);
          E.Stop := True; E.Revoked := True;
          E.Status.NeedsAuthorization := True;
          E.Status.State := oqPaused;
          E.Status.LastResult := odPaused;
          E.Status.TotalBytes := -1; E.Status.RemainingSeconds := -1;
          if TFile.Exists(OfflinePartialPath(Job)) then
            E.Status.BytesDone := TFile.GetSize(OfflinePartialPath(Job));
          if TQueueState(S)=oqCancelled then
          begin
            E.Status.State := oqCancelled; E.Cancelled := True;
            if FStateLease<>INVALID_HANDLE_VALUE then
            begin
              var Cleanup := Job; Cleanup.Authorized := True;
              if DiscardOfflinePartial(Cleanup) then E.Status.BytesDone := 0;
            end;
          end
          else if (TQueueState(S)=oqComplete) and TFile.Exists(OfflineDestinationPath(Job)) then
          begin
            E.Status.State := oqComplete; E.Status.LastResult := odComplete;
            E.Status.Destination := OfflineDestinationPath(Job);
            E.Status.BytesDone := TFile.GetSize(E.Status.Destination);
            E.Status.TotalBytes := E.Status.BytesDone;
            E.Status.NeedsAuthorization := False;
          end
          else if (TQueueState(S)=oqFailed) and Row.GetValue<Boolean>('needs_media_tools',False) then
          begin
            E.Status.State := oqFailed;
            E.Status.LastResult := odUnsupported;
            E.Status.DetailCode := 'hls-approved-media-tools-required';
          end;
          FItems.Add(E); E := nil;
        finally E.Free; end;
      end;
    finally Root.Free; end;
  except
    FItems.Clear;
    FPersistenceError := 'Saved downloads could not be read; reconnect the source and queue them again';
  end;
end;

procedure TQueue.SaveLocked;
begin
  if FStateLease=INVALID_HANDLE_VALUE then Exit;
  try
    var Root := TJSONObject.Create;
    try
      Root.AddPair('format','vlc-offline-queue-1');
      var Rows := TJSONArray.Create; Root.AddPair('jobs',Rows);
      for var E in FItems do
      begin
        var Row := TJSONObject.Create; Rows.AddElement(Row);
        Row.AddPair('source',E.Job.SourceKey); Row.AddPair('item',E.Job.ItemKey);
        Row.AddPair('directory',E.Job.Directory); Row.AddPair('sha256',E.Job.ExpectedSHA256);
        Row.AddPair('title',E.Job.Title);
        Row.AddPair('container',NormalizeOfflineExtension(E.Job.ContainerExtension));
        Row.AddPair('identity',E.Job.ContentIdentity);
        Row.AddPair('bandwidth',IntToStr(E.Job.MaxBytesPerSecond));
        // Headers can contain source-private data: rebind them from the live source after restart.
        Row.AddPair('kind',TJSONNumber.Create(Ord(E.Job.Kind)));
        var SavedState := E.Status.State;
        if E.Cancelled then SavedState := oqCancelled
        else if E.Stop and (SavedState in [oqQueued,oqRunning]) then SavedState := oqPaused;
        Row.AddPair('state',TJSONNumber.Create(Ord(SavedState)));
        if (SavedState=oqFailed) and (E.Status.DetailCode='hls-approved-media-tools-required') then
          Row.AddPair('needs_media_tools',TJSONBool.Create(True));
      end;
      var Data := ProtectIPTVData(TEncoding.UTF8.GetBytes(Root.ToJSON),True,MaxQueueBytes);
      if Length(Data)=0 then raise EConvertError.Create('Queue encryption failed');
      var Temp := FStatePath+TGUID.NewGuid.ToString+'.tmp';
      try
        var Output := TFileStream.Create(Temp,fmCreate);
        try
          Output.WriteBuffer(Data[0],Length(Data));
          if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
        finally Output.Free; end;
        if not MoveFileEx(PChar(Temp),PChar(FStatePath),
          MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
        FPersistenceError := '';
      finally if TFile.Exists(Temp) then TFile.Delete(Temp); end;
    finally Root.Free; end;
  except
    FPersistenceError := 'Download changes are in memory; queue state could not be saved';
  end;
end;

function TQueue.PersistenceError:string;
begin
  FLock.Enter;
  try Result := FPersistenceError; finally FLock.Leave; end;
end;

function TQueue.Enqueue(const Job:TOfflineJob;const Resolve:TFunc<string>;
  const MayContinue:TFunc<Boolean>):string;
begin
  Result := '';
  if not Job.Authorized or not ValidJob(Job) or not Assigned(Resolve) then Exit;
  var ID := QueueID(Job);
  FLock.Enter;
  try
    var E := Find(ID);
    if E<>nil then
    begin
      if E.Status.State=oqRunning then Exit(ID);
      var Destination:string;
      if (E.Status.State=oqComplete) and IsOfflineComplete(Job,Destination) then Exit(ID);
      // Re-queue with fresh session and policy authority, including restored
      // jobs or a completed download whose local file was removed.
      E.Resolve := Resolve; E.MayContinue := MayContinue; E.Job := Job; E.Job.PlaybackOptions := Copy(Job.PlaybackOptions); SetIdentity(E);
      E.Cancelled := False; E.Stop := False; E.Revoked := False;
      E.Status.NeedsAuthorization := False; E.Status.State := oqQueued;
      E.Status.Destination := ''; E.Status.LastResult := odUnavailable;
      E.Status.DetailCode := ''; E.Status.SegmentsDone := 0; E.Status.TotalSegments := 0;
      E.Status.BytesDone := 0; E.Status.TotalBytes := -1; E.Status.RemainingSeconds := -1;
      SaveLocked; Exit(ID);
    end;
    if FItems.Count>=MaxQueueItems then
      for var I := 0 to FItems.Count-1 do
        if FItems[I].Status.State in [oqComplete,oqCancelled] then
        begin FItems.Delete(I); Break; end;
    if FItems.Count>=MaxQueueItems then Exit;
    E := TEntry.Create; E.Job := Job; E.Job.PlaybackOptions := Copy(Job.PlaybackOptions); E.Resolve := Resolve; E.MayContinue := MayContinue; SetIdentity(E);
    E.Status.State := oqQueued; E.Status.LastResult := odUnavailable;
    E.Status.TotalBytes := -1; E.Status.RemainingSeconds := -1;
    FItems.Add(E); Result := ID; SaveLocked;
  finally FLock.Leave; end;
end;

function TQueue.BindResolver(const SourceKey,ItemKey:string; const Resolve:TFunc<string>;
  Authorized:Boolean; const MayContinue:TFunc<Boolean>; const PlaybackOptions:TArray<string>;
  const ExpectedContentIdentity:string):Integer;
begin
  Result := 0;
  if not Authorized or not Assigned(Resolve) then Exit;
  FLock.Enter;
  try
    for var E in FItems do
      if (E.Job.SourceKey=SourceKey) and (E.Job.ItemKey=ItemKey) and
        (E.Status.State in [oqPaused,oqFailed]) and
        ((E.Job.ContentIdentity='') or (E.Job.ContentIdentity=ExpectedContentIdentity)) then
      begin
        E.Resolve := Resolve; E.MayContinue := MayContinue; E.Job.Authorized := True; E.Revoked := False;
        E.Job.PlaybackOptions := Copy(PlaybackOptions);
        E.Status.NeedsAuthorization := False; Inc(Result);
      end;
  finally FLock.Leave; end;
end;

function TQueue.Snapshot:TArray<TQueueStatus>;
begin
  FLock.Enter;
  try
    SetLength(Result,FItems.Count);
    for var I := 0 to FItems.Count-1 do Result[I] := FItems[I].Status;
  finally FLock.Leave; end;
end;

function TQueue.Pause(const ID:string):Boolean;
begin
  FLock.Enter;
  try
    var E := Find(ID); Result := (E<>nil) and (E.Status.State in [oqQueued,oqRunning]);
    if Result then
    begin
      E.Stop := True;
      // A viewer pause is never auto-resumed (busy-connection retries skip it).
      E.Status.LastResult := odPaused;
      if E.Status.State=oqQueued then E.Status.State := oqPaused;
      SaveLocked;
    end;
  finally FLock.Leave; end;
end;

function TQueue.Resume(const ID:string):Boolean;
begin
  FLock.Enter;
  try
    var E := Find(ID);
    Result := (E<>nil) and (E.Status.State in [oqPaused,oqFailed]) and
      not E.Revoked and E.Job.Authorized and Assigned(E.Resolve);
    if Result then
    begin
      E.Stop := False; E.Cancelled := False; E.Status.State := oqQueued;
      E.Status.BytesPerSecond := 0; E.Status.RemainingSeconds := -1; SaveLocked;
    end;
  finally FLock.Leave; end;
end;

function TQueue.Cancel(const ID:string):Boolean;
begin
  FLock.Enter;
  try
    var E := Find(ID); Result := (E<>nil) and (E.Status.State<>oqComplete);
    if Result then
    begin
      E.Stop := True; E.Cancelled := True;
      if E.Status.State<>oqRunning then
      begin
        E.Status.State := oqCancelled; E.Resolve := nil; E.MayContinue := nil;
        // Deletion is limited to the scoped partial files. It also works for
        // a recovered job before playback authorization has been rebound.
        var Cleanup := E.Job; Cleanup.Authorized := True;
        DiscardOfflinePartial(Cleanup);
        E.Status.BytesDone := 0;
      end;
      SaveLocked;
    end;
  finally FLock.Leave; end;
end;

procedure TQueue.PauseScope(const Scope:string);
begin
  FLock.Enter;
  try
    for var E in FItems do
      if E.Job.SourceKey=Scope then
      begin
        E.Stop := True; E.Revoked := True; E.Job.Authorized := False;
        if E.Status.State in [oqQueued,oqPaused,oqFailed] then
        begin E.Resolve := nil; E.MayContinue := nil; E.Status.State := oqPaused; end;
        if not (E.Status.State in [oqComplete,oqCancelled]) then
          E.Status.NeedsAuthorization := True;
      end;
    SaveLocked;
  finally FLock.Leave; end;
end;

function TQueue.RunNext:Boolean;
begin
  Result := False;
  var E:TEntry := nil;
  var KeepAlive:IOfflineQueue := Self;
  var Job:TOfflineJob;
  var Resolve:TFunc<string>;
  var MayContinue:TFunc<Boolean>;
  FLock.Enter;
  try
    if FRunning then Exit;
    for var Entry in FItems do
      if (Entry.Status.State=oqQueued) and not Entry.Revoked and
        Entry.Job.Authorized and Assigned(Entry.Resolve) then begin E := Entry; Break; end;
    if E=nil then Exit;
    // Copy the job and callback under the queue lock. PauseScope may revoke
    // the entry while HTTP is active; it must never mutate the worker's input.
    Job := E.Job; Resolve := E.Resolve; MayContinue := E.MayContinue;
    FRunning := True; E.Status.State := oqRunning; SaveLocked;
  finally FLock.Leave; end;
  var Start := GetTickCount64;
  var Initial:Int64 := -1;
  var NextPolicyCheck:UInt64 := 0;
  var Destination:string;
  var Outcome := odUnavailable;
  try
    Outcome := DownloadOfflineMedia(Job,Resolve,
      function:Boolean
      begin
        FLock.Enter;
        try Result := E.Stop or E.Revoked; finally FLock.Leave; end;
        if Result or not Assigned(MayContinue) then Exit;
        // Stop/revocation is checked every write. Bound policy file reads to
        // once per second when a full-response download writes small buffers.
        var Tick := GetTickCount64;
        if Tick<NextPolicyCheck then Exit;
        NextPolicyCheck := Tick+1000;
        var Allowed := False;
        try Allowed := MayContinue(); except Allowed := False; end;
        if not Allowed then
        begin
          FLock.Enter;
          try
            E.Stop := True; E.Revoked := True; E.Job.Authorized := False;
            E.Status.NeedsAuthorization := True;
          finally FLock.Leave; end;
          Result := True;
        end;
      end,
      Destination,
      procedure(BytesDone,TotalBytes:Int64)
      begin
        FLock.Enter;
        try
          if Initial<0 then Initial := BytesDone;
          E.Status.BytesDone := BytesDone; E.Status.TotalBytes := TotalBytes;
          var Elapsed := GetTickCount64-Start;
          if Elapsed>0 then E.Status.BytesPerSecond := Trunc((BytesDone-Initial)*1000.0/Elapsed);
          E.Status.RemainingSeconds := -1;
          if (E.Status.BytesPerSecond>0) and (TotalBytes>=BytesDone) then
            E.Status.RemainingSeconds := (TotalBytes-BytesDone) div E.Status.BytesPerSecond;
        finally FLock.Leave; end;
      end,
      procedure(const Code:string;SegmentsDone,TotalSegments:Integer)
      begin
        FLock.Enter;
        try
          E.Status.DetailCode:=Code;E.Status.SegmentsDone:=SegmentsDone;
          E.Status.TotalSegments:=TotalSegments;
        finally FLock.Leave;end;
      end);
  finally
    Resolve := nil; MayContinue := nil;
    FLock.Enter;
    try
      E.Status.LastResult := Outcome;
      if Outcome=odComplete then
      begin
        E.Status.State := oqComplete; E.Status.Destination := Destination; E.Resolve := nil; E.MayContinue := nil;
        E.Status.NeedsAuthorization := False; E.Status.RemainingSeconds := 0;
      end
      else if E.Cancelled then
      begin
        E.Status.State := oqCancelled; E.Resolve := nil; E.MayContinue := nil;
        DiscardOfflinePartial(Job); E.Status.BytesDone := 0;
      end
      else if E.Stop or E.Revoked or (Outcome=odPaused) or (Outcome=odBusy) then E.Status.State := oqPaused
      else E.Status.State := oqFailed;
      if E.Revoked then begin E.Resolve := nil; E.MayContinue := nil; end;
      E.Status.BytesPerSecond := 0;
      FRunning := False; SaveLocked;
    finally FLock.Leave; end;
  end;
  Result := True;
end;

end.
