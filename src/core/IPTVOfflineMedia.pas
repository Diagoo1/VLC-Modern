unit IPTVOfflineMedia;

interface

uses System.SysUtils;

type
  TOfflineMediaKind = (omMovie, omEpisode);
  TOfflineResult = (odComplete, odPaused, odBusy, odDenied, odUnavailable, odInvalid, odUnsupported);
  TOfflineProgress = reference to procedure(BytesDone, TotalBytes:Int64);
  TOfflineDetails = reference to procedure(const Code:string;SegmentsDone,TotalSegments:Integer);
  TOfflineJob = record
    SourceKey, ItemKey, Directory, Title: string;
    Kind: TOfflineMediaKind;
    Authorized: Boolean;
    ExpectedSHA256, ContainerExtension, ContentIdentity: string;
    PlaybackOptions: TArray<string>;
    MaxBytesPerSecond: Int64;
  end;

function NormalizeOfflineExtension(const Extension:string):string;
procedure SetIPTVDownloadBandwidth(BytesPerSecond:Int64);
function IPTVDownloadBandwidth:Int64;
// Direct MP4/MKV/TS plus finite HLS. The small native path handles ordinary
// clear TS/fMP4; approved MediaTool remux handles separate A/V, discontinuities,
// changing maps and authorized identity AES-128. DRM requires its own license path.
function DownloadOfflineMedia(const Job:TOfflineJob; const Resolve:TFunc<string>;
  const Pause:TFunc<Boolean>; out Destination:string; const Progress:TOfflineProgress=nil;
  const Details:TOfflineDetails=nil):TOfflineResult;

// Backward-compatible entry point; the generic transport honors Job.ContainerExtension.
// Call on a worker. Resolve from the current session on each run.
// Returning True from Pause preserves the last committed range.
function DownloadOfflineMP4(const Job: TOfflineJob; const Resolve: TFunc<string>;
  const Pause: TFunc<Boolean>; out Destination: string; const Progress:TOfflineProgress = nil): TOfflineResult;

function OfflineDestinationPath(const Job:TOfflineJob):string;
function OfflinePartialPath(const Job:TOfflineJob):string;
function IsOfflineComplete(const Job:TOfflineJob; out Destination:string):Boolean;
function DiscardOfflinePartial(const Job:TOfflineJob):Boolean;

implementation

uses Winapi.Windows, System.Classes, System.Hash, System.IOUtils,
  System.Net.HttpClient, System.Net.URLClient, System.RegularExpressions,
  System.SyncObjs, System.Math, System.StrUtils, IPTVCatalogSupport, IPTVPlaybackCore, IPTVHLSDownload, IPTVHLSRemux, IPTVHLSStage;

const
  ChunkSize = 1024 * 1024;
  MaxMediaBytes: Int64 = 16 * Int64(1024) * 1024 * 1024;
  StorageReserve: Int64 = 32 * Int64(1024) * 1024;

var BandwidthLock:TCriticalSection; BandwidthLimit:Int64;

type
  TTransferLimiter = class
    Limit:Int64;
    NextTick:UInt64;
    procedure Consume(Count:Integer;const Pause:TFunc<Boolean>);
  end;
  ERangeTooLarge = class(EStreamError);
  TChunkStream = class(TMemoryStream)
    Pause: TFunc<Boolean>;
    Limiter:TTransferLimiter;
    Exceeded:Boolean;
    function Write(const Buffer; Count: Longint): Longint; override;
  end;

  TFullMediaStream = class(TFileStream)
    Pause: TFunc<Boolean>;
    SizeLimit: Int64;
    Limiter:TTransferLimiter;
    Progress: TOfflineProgress;
    function Write(const Buffer; Count: Longint): Longint; override;
  end;

procedure CheckPause(const Pause:TFunc<Boolean>);
begin
  if Assigned(Pause) and Pause() then raise EAbort.Create('Paused');
end;

procedure SetIPTVDownloadBandwidth(BytesPerSecond:Int64);
begin
  if BytesPerSecond<0 then BytesPerSecond:=0;
  if (BytesPerSecond>0) and (BytesPerSecond<16384) then BytesPerSecond:=16384;
  BandwidthLock.Enter;
  try BandwidthLimit:=Min(BytesPerSecond,Int64(1024)*1024*1024);
  finally BandwidthLock.Leave;end;
end;

function IPTVDownloadBandwidth:Int64;
begin BandwidthLock.Enter;try Result:=BandwidthLimit;finally BandwidthLock.Leave;end;end;

procedure TTransferLimiter.Consume(Count:Integer;const Pause:TFunc<Boolean>);
begin
  var Rate:=IPTVDownloadBandwidth;
  if (Limit>0) and ((Rate=0) or (Limit<Rate)) then Rate:=Limit;
  if (Rate<=0) or (Count<=0) then Exit;
  Rate:=Max(Int64(16384),Rate);
  var Tick:=GetTickCount64;
  if NextTick<Tick then NextTick:=Tick;
  NextTick:=NextTick+UInt64((Int64(Count)*1000+Rate-1) div Rate);
  while True do
  begin
    CheckPause(Pause);
    Tick:=GetTickCount64;
    if Tick>=NextTick then Break;
    var Remaining:=NextTick-Tick;
    if Remaining>50 then Remaining:=50;
    if Remaining>0 then Sleep(Cardinal(Remaining));
  end;
end;

function TFullMediaStream.Write(const Buffer; Count: Longint): Longint;
begin
  CheckPause(Pause);
  if (Count < 0) or (Position + Count > SizeLimit) then
    raise EStreamError.Create('Media exceeds available storage');
  if Assigned(Limiter) then Limiter.Consume(Count,Pause);
  Result := inherited Write(Buffer, Count);
  if Assigned(Progress) then Progress(Position,-1);
end;

function TChunkStream.Write(const Buffer; Count: Longint): Longint;
begin
  CheckPause(Pause);
  if (Count < 0) or (Position + Count > ChunkSize) then
  begin Exceeded:=True;raise ERangeTooLarge.Create('Response exceeded requested range');end;
  if Assigned(Limiter) then Limiter.Consume(Count,Pause);
  Result := inherited Write(Buffer, Count);
end;

function NormalizeOfflineExtension(const Extension:string):string;
begin
  Result:=LowerCase(Trim(Extension));
  if (Result<>'') and (Result[1]='.') then Delete(Result,1,1);
  if Result='' then Result:='mp4';
  if not ((Result='mp4') or (Result='mkv') or (Result='ts')) then Result:='';
end;

function ValidMedia(const Path,Extension:string):Boolean;
var Header:array[0..939] of Byte;
begin
  Result:=False;
  var Stream:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    var Count:=Stream.Read(Header,SizeOf(Header));
    var Ext:=NormalizeOfflineExtension(Extension);
    if Ext='mp4' then Result:=(Count>=8) and (Header[4]=$66) and
      (Header[5]=$74) and (Header[6]=$79) and (Header[7]=$70)
    else if Ext='mkv' then Result:=(Count>=4) and (Header[0]=$1A) and
      (Header[1]=$45) and (Header[2]=$DF) and (Header[3]=$A3)
    else if Ext='ts' then
    begin
      if (Count<SizeOf(Header)) or (Stream.Size mod 188<>0) then Exit;
      Result:=True;
      for var I:=0 to 4 do if Header[I*188]<>$47 then Exit(False);
    end;
  finally Stream.Free;end;
end;

function ValidDownloadURL(const URL:string):Boolean;
begin
  Result:=False;
  if (Length(URL)>16384) or TRegEx.IsMatch(URL,'[\x00-\x20]') then Exit;
  try
    var URI:=TURI.Create(URL);
    Result:=(SameText(URI.Scheme,'http') or SameText(URI.Scheme,'https')) and
      (URI.Host<>'') and (URI.Username='') and (URI.Password='');
  except Result:=False;end;
end;

procedure ApplyDownloadHeaders(HTTP:THTTPClient;const Options:TArray<string>);
begin
  var Agent:='';var Referrer:='';
  for var Value in Options do
    if Value.StartsWith(':http-user-agent=') then Agent:=Copy(Value,18,MaxInt)
    else if Value.StartsWith(':http-referrer=') then Referrer:=Copy(Value,16,MaxInt);
  for var Value in PlaylistPlaybackOptions(Agent,Referrer) do
    if Value.StartsWith(':http-user-agent=') then HTTP.UserAgent:=Copy(Value,18,MaxInt)
    else if Value.StartsWith(':http-referrer=') then HTTP.CustomHeaders['Referer']:=Copy(Value,16,MaxInt);
end;

function MatchesDigest(const Path,Expected:string; const Pause:TFunc<Boolean>):Boolean;
begin
  CheckPause(Pause);
  if Expected='' then Exit(True);
  var Input := TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    if Input.Size>MaxMediaBytes then Exit(False);
    var Hash := THashSHA2.Create;
    var Buffer:TBytes; SetLength(Buffer,64*1024);
    repeat
      CheckPause(Pause);
      var Count := Input.Read(Buffer[0],Length(Buffer));
      if Count<0 then raise EReadError.Create('Could not verify downloaded media');
      if Count=0 then Break;
      Hash.Update(Buffer,Cardinal(Count));
    until False;
    CheckPause(Pause);
    Result := SameText(Expected,Hash.HashAsString);
  finally Input.Free; end;
end;

function DownloadFresh(HTTP: THTTPClient; const URL, Target: string; const Job: TOfflineJob;
  const Pause: TFunc<Boolean>; const Progress:TOfflineProgress;Limiter:TTransferLimiter): TOfflineResult;
var FreeBytes, VolumeBytes: Int64;
begin
  Result := odUnavailable;
  if not GetDiskFreeSpaceEx(PChar(Job.Directory), FreeBytes, VolumeBytes, nil) or
    (FreeBytes<=StorageReserve) then Exit;
  var Temp := Target + '.fresh';
  CheckPause(Pause);
  try
    var Output := TFullMediaStream.Create(Temp, fmCreate);
    try
      Output.Pause := Pause;
      Output.Limiter := Limiter;
      Output.Progress := Progress;
      Output.SizeLimit := FreeBytes-StorageReserve;
      if Output.SizeLimit > MaxMediaBytes then Output.SizeLimit := MaxMediaBytes;
      var Reply := HTTP.Get(URL, Output, [TNameValuePair.Create('Accept-Encoding', 'identity')]);
      CheckPause(Pause);
      if (Reply.StatusCode <> 200) or (Reply.ContentLength <= 0) or
         (Reply.ContentLength <> Output.Size) then Exit;
      if not FlushFileBuffers(Output.Handle) then Exit;
      if Assigned(Progress) then Progress(Output.Size,Output.Size);
    finally
      Output.Free;
    end;
    CheckPause(Pause);
    if not ValidMedia(Temp,Job.ContainerExtension) or not MatchesDigest(Temp,Job.ExpectedSHA256,Pause) then Exit(odInvalid);
    CheckPause(Pause);
    if MoveFileEx(PChar(Temp), PChar(Target), MOVEFILE_WRITE_THROUGH) then Result := odComplete;
  finally
    if TFile.Exists(Temp) then TFile.Delete(Temp);
  end;
end;

function OfflineDestinationPath(const Job:TOfflineJob):string;
begin
  Result := TPath.Combine(Job.Directory,THashSHA2.GetHashString(Job.SourceKey+#0+
    IntToStr(Ord(Job.Kind))+#0+Job.ItemKey)+'.'+NormalizeOfflineExtension(Job.ContainerExtension));
end;

function OfflinePartialPath(const Job:TOfflineJob):string;
begin Result := OfflineDestinationPath(Job)+'.part'; end;

function IsOfflineComplete(const Job:TOfflineJob; out Destination:string):Boolean;
begin
  Result := False; Destination := '';
  if (Job.SourceKey='') or (Job.ItemKey='') or not TPath.IsPathRooted(Job.Directory) or
    (NormalizeOfflineExtension(Job.ContainerExtension)='') then Exit;
  try
    var Target := OfflineDestinationPath(Job);
    if not TFile.Exists(Target) or not ValidMedia(Target,Job.ContainerExtension) then Exit;
    if not MatchesDigest(Target,Job.ExpectedSHA256,nil) then Exit;
    Destination := Target; Result := True;
  except Result := False; end;
end;

function DiscardOfflinePartial(const Job:TOfflineJob):Boolean;
begin
  Result := False;
  if not Job.Authorized or (Job.SourceKey='') or (Job.ItemKey='') or not TPath.IsPathRooted(Job.Directory) or
    (NormalizeOfflineExtension(Job.ContainerExtension)='') then Exit;
  var Lock := CreateMutex(nil,False,PChar('Local\VLCModernOfflineTransfer'));
  if Lock=0 then Exit;
  try
    if not (WaitForSingleObject(Lock,0) in [WAIT_OBJECT_0,WAIT_ABANDONED]) then Exit;
    try
      try
        var Part := OfflinePartialPath(Job);
        var State := ChangeFileExt(Part,'.state');
        if TFile.Exists(Part) then TFile.Delete(Part);
        if TFile.Exists(State) then TFile.Delete(State);
        var Target:=OfflineDestinationPath(Job);
        var Extras:TArray<string>:=[Target+'.hls.state',Target+'.hls.state.tmp',Target+'.segment.tmp',Target+'.fresh'];
        for var Extra in Extras do
          if TFile.Exists(Extra) then TFile.Delete(Extra);
        Result := DiscardIPTVHLSCheckpoint(Job.Directory,Job.SourceKey+#0+Job.ItemKey+#0+Job.ContentIdentity);
      except Result := False; end;
    finally ReleaseMutex(Lock); end;
  finally CloseHandle(Lock); end;
end;

function DownloadOfflineMedia(const Job: TOfflineJob; const Resolve: TFunc<string>;
  const Pause: TFunc<Boolean>; out Destination: string; const Progress:TOfflineProgress;
  const Details:TOfflineDetails): TOfflineResult;
begin
  var PauseObserved := False;
  var Stop:TFunc<Boolean> := function:Boolean
  begin
    Result := PauseObserved or (Assigned(Pause) and Pause());
    PauseObserved := Result;
  end;
  Destination := '';
  Result := odDenied;
  if not Job.Authorized or not Assigned(Resolve) or (Job.SourceKey = '') or
     (Job.ItemKey = '') or not TPath.IsPathRooted(Job.Directory) then Exit;
  if (NormalizeOfflineExtension(Job.ContainerExtension)='') or (Length(Job.SourceKey)>256) or
    (Length(Job.ItemKey)>2048) or (Length(Job.PlaybackOptions)>16) or (Length(Job.ContentIdentity)>256) or
    (Job.MaxBytesPerSecond<0) or (Job.MaxBytesPerSecond>Int64(1024)*1024*1024) or
    ((Job.ExpectedSHA256<>'') and not TRegEx.IsMatch(Job.ExpectedSHA256,'\A[0-9a-fA-F]{64}\z')) then Exit(odInvalid);
  var Target := OfflineDestinationPath(Job);
  var Part := Target + '.part';
  var State := Target + '.state';
  var Lock := CreateMutex(nil, False, PChar('Local\VLCModernOfflineTransfer'));
  if Lock = 0 then Exit(odUnavailable);
  try
    if not (WaitForSingleObject(Lock, 0) in [WAIT_OBJECT_0, WAIT_ABANDONED]) then Exit(odBusy);
    try
      try
        TDirectory.CreateDirectory(Job.Directory);
        if Assigned(Stop) and Stop() then Exit(odPaused);
        if TFile.Exists(Target) then
        begin
          if not ValidMedia(Target,Job.ContainerExtension) or not MatchesDigest(Target,Job.ExpectedSHA256,Stop) then Exit(odInvalid);
          CheckPause(Stop);
          Destination := Target;
          Exit(odComplete);
        end;
        var Offset: Int64 := 0;
        var Validator := '';
        if TFile.Exists(State) and TFile.Exists(Part) and (TFile.GetSize(State) <= 512) then
        begin
          Validator := TFile.ReadAllText(State, TEncoding.UTF8);
          if TRegEx.IsMatch(Validator, '^"[!#-~]{1,200}"$') then Offset := TFile.GetSize(Part)
          else Validator := '';
        end;
        var Lease:=TryAcquireIPTVConnection(Job.SourceKey,'download:'+THashSHA2.GetHashString(Job.ItemKey));
        if Lease=nil then Exit(odBusy);
        var URL := Resolve();
        if not ValidDownloadURL(URL) then Exit(odInvalid);
        var Limiter:=TTransferLimiter.Create;
        var HTTP:THTTPClient:=nil;
        Limiter.Limit:=Max(Int64(0),Job.MaxBytesPerSecond);
        try
          HTTP:=THTTPClient.Create;
          HTTP.ConnectionTimeout := 5000;
          HTTP.ResponseTimeout := 15000;
          HTTP.HandleRedirects := False;
          ApplyDownloadHeaders(HTTP,Job.PlaybackOptions);
          if IsHLSDownloadURL(URL) then
          begin
            var Reason:string;
            var HLS:=hrUnsupported;
            if NormalizeOfflineExtension(Job.ContainerExtension)<>'mkv' then
              HLS:=DownloadHLSVOD(HTTP,URL,Target,Job.ExpectedSHA256,Resolve,Stop,
                procedure(Count:Integer) begin Limiter.Consume(Count,Stop);end,
                procedure(Done,Total:Int64) begin if Assigned(Progress) then Progress(Done,Total);end,
                procedure(const Code:string;Done,Total:Integer)
                begin if Assigned(Details) then Details(Code,Done,Total);end,Reason);
            if HLS=hrUnsupported then
            begin
              // The legacy parser rejects advanced manifests before appending
              // output. The remux adapter has a separate authenticated segment
              // checkpoint and atomic output; never concatenate mixed formats.
              HLS:=RemuxIPTVHLSVOD(URL,Target,Job.SourceKey+#0+Job.ItemKey+#0+Job.ContentIdentity,
                Job.ExpectedSHA256,Job.PlaybackOptions,Stop,
                procedure(Count:Integer) begin Limiter.Consume(Count,Stop);end,
                procedure(Done,Total:Int64) begin if Assigned(Progress) then Progress(Done,Total);end,
                procedure(const Code:string;Done,Total:Integer)
                begin if Assigned(Details) then Details(Code,Done,Total);end,Reason);
              if (HLS<>hrComplete) and (Reason<>'') and Assigned(Details) then
                Details(Reason,0,0);
            end;
            // HLS reports its terminal state with the committed segment count.
            case HLS of
              hrComplete:begin Destination:=Target;Result:=odComplete;end;
              hrPaused:Result:=odPaused;
              hrInvalid:Result:=odInvalid;
              hrUnsupported:Result:=odUnsupported;
            else Result:=odUnavailable;end;
            Exit;
          end;
          if Offset>MaxMediaBytes then Exit(odInvalid);
          if TFile.Exists(Part) and (TFile.GetSize(Part)>0) and (Offset=0) then
            Exit(odInvalid); // Unverifiable partial data requires explicit discard.
          var Total: Int64 := -1;
          var Refreshed := False;
          var NetworkRetries := 0;
          var Redirects := 0;
          repeat
            if Assigned(Stop) and Stop() then Exit(odPaused);
            var Headers: TNetHeaders := [TNameValuePair.Create('Range',
              Format('bytes=%d-%d',[Offset, Offset + ChunkSize - 1])),
              TNameValuePair.Create('Accept-Encoding','identity')];
            if (Offset > 0) and (Validator <> '') and not StartsText('"len-',Validator) then
              Headers := Headers + [TNameValuePair.Create('If-Range',Validator)];
            var Data := TChunkStream.Create;
            try
              Data.Pause := Stop;
              Data.Limiter := Limiter;
              var Reply: IHTTPResponse;
              try
                Reply := HTTP.Get(URL, Data, Headers);
                CheckPause(Stop);
              except
                on E: Exception do
                begin
                  if PauseObserved then raise;
                  if not Data.Exceeded then raise;
                  Result := DownloadFresh(HTTP, URL, Target, Job, Stop, Progress,Limiter);
                  if Result = odComplete then
                  begin
                    Destination := Target;
                    if TFile.Exists(Part) then TFile.Delete(Part);
                    if TFile.Exists(State) then TFile.Delete(State);
                  end;
                  Exit;
                end;
              end;
              if ((Reply.StatusCode=401) or (Reply.StatusCode=403)) and not Refreshed then
              begin
                CheckPause(Stop);Refreshed:=True;
                var FreshURL:=Resolve();
                if not ValidDownloadURL(FreshURL) or (FreshURL=URL) then Exit(odUnavailable);
                URL:=FreshURL;Continue;
              end;
              // Provider links (Stalker create_link) commonly answer with a
              // redirect to the file host. Follow a few, validating each target.
              var Code:=Reply.StatusCode;
              if ((Code=301) or (Code=302) or (Code=303) or (Code=307) or (Code=308)) and (Offset=0) then
              begin
                var Location:=Trim(Reply.HeaderValue['Location']);
                if StartsText('/',Location) and not StartsText('//',Location) then
                begin
                  var Base:=TURI.Create(URL);
                  Location:=Base.Scheme+'://'+Base.Host+
                    IfThen((Base.Port>0) and not (((Base.Port=80) and SameText(Base.Scheme,'http')) or
                      ((Base.Port=443) and SameText(Base.Scheme,'https'))),':'+IntToStr(Base.Port),'')+Location;
                end;
                Inc(Redirects);
                if (Redirects>5) or not ValidDownloadURL(Location) then Exit(odUnavailable);
                URL:=Location;Continue;
              end;
              if ((Reply.StatusCode=429) or (Reply.StatusCode=500) or (Reply.StatusCode=502) or (Reply.StatusCode=503) or (Reply.StatusCode=504)) and (NetworkRetries<2) then
              begin
                Inc(NetworkRetries);
                for var I:=1 to NetworkRetries*20 do begin CheckPause(Stop);Sleep(50);end;
                Continue;
              end;
              var ETag := Reply.HeaderValue['ETag'];
              // Many file hosts send no strong ETag. The full entity length from
              // Content-Range then identifies the file for a safe resume (a
              // changed file is refused instead of appended to).
              if (Reply.StatusCode=206) and not TRegEx.IsMatch(ETag,'^"[!#-~]{1,200}"$') then
              begin
                var EntityLength:=TRegEx.Match(Reply.HeaderValue['Content-Range'],'/([0-9]+)$');
                if EntityLength.Success then ETag:='"len-'+EntityLength.Groups[1].Value+'"';
              end;
              {$IFDEF QA_HOOK}
              try TFile.AppendAllText(ExtractFilePath(ParamStr(0))+'qa_offline.txt',
                Format('status=%d etag=%s len=%d size=%d range=%s loc=%s offset=%d'#13#10,[Reply.StatusCode,
                BoolToStr(ETag<>'',True),Reply.ContentLength,Data.Size,Reply.HeaderValue['Content-Range'],
                BoolToStr(Reply.HeaderValue['Location']<>'',True),Offset])); except end;
              {$ENDIF}
              if (Offset>0) and (Reply.StatusCode=200) then
              begin
                // A server that ignores Range must not truncate resumable
                // bytes. Build a separate fresh file and publish only on a
                // fully validated response; pause/failure preserves .part.
                Result:=DownloadFresh(HTTP,URL,Target,Job,Stop,Progress,Limiter);
                if Result=odComplete then
                begin
                  Destination:=Target;
                  if TFile.Exists(Part) then TFile.Delete(Part);
                  if TFile.Exists(State) then TFile.Delete(State);
                end;
                Exit;
              end;
              if (Offset>0) and ((Reply.StatusCode=416) or
                ((Reply.StatusCode=206) and (ETag<>Validator))) then
                Exit(odInvalid); // Keep old bytes; explicit discard permits a new entity.
              if Reply.StatusCode = 206 then
              begin
                var Range := TRegEx.Match(Reply.HeaderValue['Content-Range'],
                  '^bytes ([0-9]+)-([0-9]+)/([0-9]+)$');
                if not Range.Success then Exit(odInvalid);
                var First := StrToInt64Def(Range.Groups[1].Value,-1);
                var Last := StrToInt64Def(Range.Groups[2].Value,-1);
                var Length := StrToInt64Def(Range.Groups[3].Value,-1);
                if (First <> Offset) or (Last < First) or (Length <= Last) or
                   (Length > MaxMediaBytes) or (Last - First + 1 <> Data.Size) or
                   ((Total >= 0) and (Total <> Length)) then Exit(odInvalid);
                Total := Length;
                if (Last + 1 < Total) and not TRegEx.IsMatch(ETag,'^"[!#-~]{1,200}"$') then
                  Exit(odUnavailable);
              end
              else if (Reply.StatusCode = 200) and (Offset = 0) and
                (Reply.ContentLength = Data.Size) and (Data.Size > 0) then Total := Data.Size
              else Exit(odUnavailable);
              var FreeBytes, VolumeBytes: Int64;
              if not GetDiskFreeSpaceEx(PChar(Job.Directory), FreeBytes, VolumeBytes, nil) or
                 (FreeBytes < Total - Offset + StorageReserve) then Exit(odUnavailable);
              // The in-flight memory buffer is discarded on pause; only
              // validated, flushed ranges become resumable progress.
              CheckPause(Stop);
              if Offset = 0 then
              begin
                if TFile.Exists(State) then TFile.Delete(State);
                var Empty := TFileStream.Create(Part, fmCreate);
                Empty.Free;
                TFile.WriteAllText(State + '.tmp', ETag, TEncoding.UTF8);
                if not MoveFileEx(PChar(State+'.tmp'),PChar(State),
                  MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then Exit(odUnavailable);
                Validator := ETag;
              end;
              var Output := TFileStream.Create(Part, fmOpenReadWrite or fmShareExclusive);
              try
                if Output.Size <> Offset then Exit(odInvalid);
                Output.Position := Offset;
                Data.Position := 0;
                Output.CopyFrom(Data,Data.Size);
                if not FlushFileBuffers(Output.Handle) then Exit(odUnavailable);
                Offset := Output.Position;
              finally
                Output.Free;
              end;
              if Assigned(Progress) then Progress(Offset,Total);
            finally
              Data.Free;
            end;
          until (Total >= 0) and (Offset = Total);
        finally
          Limiter.Free;HTTP.Free;
        end;
        CheckPause(Stop);
        if not ValidMedia(Part,Job.ContainerExtension) or not MatchesDigest(Part,Job.ExpectedSHA256,Stop) then Exit(odInvalid);
        // Do not publish a newly downloaded file after an observed stop or
        // revoked policy. Cancellation during hashing leaves the .part intact.
        CheckPause(Stop);
        if not MoveFileEx(PChar(Part), PChar(Target), MOVEFILE_WRITE_THROUGH) then Exit(odUnavailable);
        Destination := Target;
        Result := odComplete;
        if TFile.Exists(State) then TFile.Delete(State);
      except
        on E: EAbort do Result := odPaused;
        on E: Exception do
          if PauseObserved then Result := odPaused else Result := odUnavailable;
      end;
    finally
      ReleaseMutex(Lock);
    end;
  finally
    CloseHandle(Lock);
  end;
end;

function DownloadOfflineMP4(const Job:TOfflineJob;const Resolve:TFunc<string>;
  const Pause:TFunc<Boolean>;out Destination:string;const Progress:TOfflineProgress):TOfflineResult;
begin Result:=DownloadOfflineMedia(Job,Resolve,Pause,Destination,Progress);end;

initialization
  BandwidthLock:=TCriticalSection.Create;
finalization
  BandwidthLock.Free;
end.
