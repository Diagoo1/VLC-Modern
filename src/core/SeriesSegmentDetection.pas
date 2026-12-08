unit SeriesSegmentDetection;

interface

uses System.SysUtils,SeriesPlaybackPolicy;

type
  TSegmentFingerprint=record Hash:UInt64;Mean,Contrast:Integer;end;
  TSegmentFrames=TArray<TSegmentFingerprint>;
  TMatchingSegment=record
    StartA,EndA,StartB,EndB,Confidence:Integer;
    Found:Boolean;
  end;
  TDetectedEpisodeSegments=record
    Path,FileKey:string;
    DurationMS:Int64;
    Rule:TSeriesSkipRule;
    Confidence:Integer;
  end;

function FingerprintSegmentFrame(const Bytes:TBytes;Offset:Integer):TSegmentFingerprint;
function MatchEpisodeSegments(const A,B:TSegmentFrames;const Cancel:TFunc<Boolean>):TMatchingSegment;
// An explicit background job analyzes THREE distinct episodes from the same
// folder/parsed series. Common opening/ending ranges require two agreements.
function DetectSeriesSegments(const CurrentPath:string;const Cancel:TFunc<Boolean>;
  out Episodes:TArray<TDetectedEpisodeSegments>;out ErrorText:string):Boolean;
procedure StoreDetectedEpisodeSegments(const Episodes:TArray<TDetectedEpisodeSegments>;
  const Cancel:TFunc<Boolean>);
function ReadDetectedEpisodeSegments(const FileKey:string;out Rule:TSeriesSkipRule):Boolean;
procedure DeleteDetectedEpisodeSegments(const FileKey:string);

implementation

uses Winapi.Windows,System.Classes,System.Math,System.IOUtils,System.StrUtils,
  System.Generics.Collections,System.DateUtils,MediaIdentity,MediaToolProcess,
  MediaToolRuntime,MediaToolProbe,MediaWorkCoordinator,IPTVSQLite,PlayerPaths;

const FrameBytes=32*18;MaxFrames=600;MinCommonSeconds=12;
  SegmentSchema='CREATE TABLE IF NOT EXISTS episode_segments(file_key TEXT PRIMARY KEY,'+
    'intro_start INTEGER NOT NULL,intro_end INTEGER NOT NULL,outro_start_from_end INTEGER NOT NULL,'+
    'outro_tail INTEGER NOT NULL,duration INTEGER NOT NULL,confidence INTEGER NOT NULL,analyzed INTEGER NOT NULL);';

function BitCount(Value:UInt64):Integer;
begin Result:=0;while Value<>0 do begin Value:=Value and (Value-1);Inc(Result);end;end;

function FingerprintSegmentFrame(const Bytes:TBytes;Offset:Integer):TSegmentFingerprint;
var Sum,Squares:Integer;
begin
  Result:=Default(TSegmentFingerprint);
  if (Offset<0) or (Offset>Length(Bytes)-FrameBytes) then Exit;
  Sum:=0;Squares:=0;
  for var I:=0 to FrameBytes-1 do begin var V:=Integer(Bytes[Offset+I]);Inc(Sum,V);Inc(Squares,V*V);end;
  Result.Mean:=Sum div FrameBytes;
  Result.Contrast:=Max(0,Squares div FrameBytes-Result.Mean*Result.Mean);
  for var Y:=0 to 7 do for var X:=0 to 7 do
  begin
    var Row:=1+Y*2;var Column:=1+X*4;
    if Bytes[Offset+Row*32+Column]>Bytes[Offset+Row*32+Min(Column+3,31)] then
      Result.Hash:=Result.Hash or (UInt64(1) shl (Y*8+X));
  end;
end;

function Similar(const A,B:TSegmentFingerprint):Boolean;
begin
  Result:=(A.Contrast>=64) and (B.Contrast>=64) and
    (Abs(A.Mean-B.Mean)<=35) and (BitCount(A.Hash xor B.Hash)<=7);
end;

function MatchEpisodeSegments(const A,B:TSegmentFrames;const Cancel:TFunc<Boolean>):TMatchingSegment;
begin
  Result:=Default(TMatchingSegment);
  if (Length(A)<MinCommonSeconds) or (Length(B)<MinCommonSeconds) or
    (Length(A)>MaxFrames) or (Length(B)>MaxFrames) then Exit;
  for var Offset:=-Length(B)+MinCommonSeconds to Length(A)-MinCommonSeconds do
  begin
    if Assigned(Cancel) and Cancel() then Exit(Default(TMatchingSegment));
    var I:=Max(0,Offset);var J:=Max(0,-Offset);
    var StartI:=-1;var StartJ:=-1;var Good:=0;var Dynamic:=0;var Missed:=0;
    while (I<Length(A)) and (J<Length(B)) do
    begin
      if Similar(A[I],B[J]) then
      begin
        if StartI<0 then begin StartI:=I;StartJ:=J;Good:=0;Dynamic:=0;end;
        Inc(Good);Missed:=0;
        if (I>StartI) and (BitCount(A[I].Hash xor A[I-1].Hash)>=4) then Inc(Dynamic);
        var Span:=I-StartI+1;
        var Confidence:=Good*1000 div Span;
        if (Span>=MinCommonSeconds) and (Span<=240) and (Confidence>=940) and
          (Dynamic>=Max(4,Span div 5)) and
          ((not Result.Found) or (Span>Result.EndA-Result.StartA) or
          ((Span=Result.EndA-Result.StartA) and (Confidence>Result.Confidence))) then
        begin
          Result.Found:=True;Result.StartA:=StartI;Result.EndA:=I+1;
          Result.StartB:=StartJ;Result.EndB:=J+1;Result.Confidence:=Confidence;
        end;
        if Span>=240 then begin StartI:=-1;Good:=0;Dynamic:=0;end;
      end
      else
      begin
        Inc(Missed);
        // A chain that has not yet proven itself (fewer than three matches) must not bridge a gap:
        // one coincidental look-alike frame in a cold open could otherwise swallow the real segment.
        if (Missed>2) or (Good<3) or (A[I].Contrast<64) or (B[J].Contrast<64) then
        begin StartI:=-1;Good:=0;Dynamic:=0;end;
      end;
      Inc(I);Inc(J);
    end;
  end;
end;

function CandidateEpisodes(const Current:string;const Cancel:TFunc<Boolean>):TArray<string>;
var Search:TSearchRec;Candidates:TStringList;Code,Count:Integer;
begin
  Result:=nil;var Key:=LocalSeriesKey(Current);if Key='' then Exit;
  Candidates:=TStringList.Create;
  try
    Candidates.CaseSensitive:=False;Candidates.Sorted:=True;Candidates.Duplicates:=dupIgnore;Count:=0;
    var Folder:=ExtractFilePath(TPath.GetFullPath(Current));
    if FindFirst(Folder+'*',faAnyFile,Search)<>0 then Exit;
    try
      repeat
        if Assigned(Cancel) and Cancel() then Exit;
        Inc(Count);if Count>4096 then Break;
        if ((Search.Attr and (faDirectory or faSymLink))=0) and
          IsLocalMediaExtension(ExtractFileExt(Search.Name)) then
        begin
          var Path:=Folder+Search.Name;
          if not SameText(Path,Current) and (LocalSeriesKey(Path)=Key) then Candidates.Add(Path);
        end;
        Code:=FindNext(Search);
      until Code<>0;
    finally System.SysUtils.FindClose(Search);end;
    if Candidates.Count<2 then Exit;
    Result:=TArray<string>.Create(Current,Candidates[0],Candidates[1]);
  finally Candidates.Free;end;
end;

function ReadFingerprints(const Runtime:TMediaToolRuntime;const Path:string;
  StreamIndex,StartSeconds,Seconds:Integer;const Cancel:TFunc<Boolean>;out Frames:TSegmentFrames;
  out ErrorText:string):Boolean;
var Bytes:TBytesStream;
begin
  Result:=False;Frames:=nil;ErrorText:='';Bytes:=TBytesStream.Create;
  try
    var Options:=DefaultMediaToolRunOptions(600000);
    Options.MemoryLimitMB:=768;Options.CaptureOutput:=False;Options.ParseProgress:=True;
    var OutputLimit:=Int64(Seconds+2)*FrameBytes;
    Options.StreamLimitBytes:=OutputLimit;
    Options.StdoutSink:=procedure(const Data:TBytes;Count:Integer)
      begin
        if (Count<0) or (Count>Length(Data)) or (Bytes.Size>OutputLimit-Count) then
          raise Exception.Create('Segment fingerprint output limit exceeded.');
        if Count>0 then Bytes.WriteBuffer(Data[0],Count);
      end;
    var Args:TArray<string>:= ['-hide_banner','-nostdin','-loglevel','error','-progress','pipe:2',
      '-protocol_whitelist','file,pipe','-threads','1','-ss',IntToStr(StartSeconds),'-i',Path,
      '-t',IntToStr(Seconds),'-map','0:'+IntToStr(StreamIndex),'-an','-sn','-dn','-vf','fps=1,scale=32:18:flags=area,format=gray',
      '-threads','1','-c:v','rawvideo','-f','rawvideo','pipe:1'];
    var Run:TMediaToolRunResult;
    if not RunMediaToolProcess(Runtime.FFmpegPath,Args,'',Options,Cancel,nil,Run) then
    begin ErrorText:='Episode fingerprint decoding failed, was cancelled or reached its deadline.';Exit;end;
    if (Bytes.Size mod FrameBytes<>0) or (Bytes.Size<MinCommonSeconds*FrameBytes) then
    begin ErrorText:='The episode does not contain enough usable video frames.';Exit;end;
    SetLength(Frames,Integer(Min(Int64(MaxFrames),Bytes.Size div FrameBytes)));
    for var I:=0 to High(Frames) do Frames[I]:=FingerprintSegmentFrame(Bytes.Bytes,I*FrameBytes);
    Result:=True;
  finally Bytes.Free;end;
end;

function DetectSeriesSegments(const CurrentPath:string;const Cancel:TFunc<Boolean>;
  out Episodes:TArray<TDetectedEpisodeSegments>;out ErrorText:string):Boolean;
var Runtime:TMediaToolRuntime;Lease:IMediaWorkLease;
    Opening,Ending:array[0..2] of TSegmentFrames;
    TailStarts:array[0..2] of Integer;ShouldStop:TFunc<Boolean>;
  procedure ApplyAgreement(const Windows:array of TSegmentFrames;AtEnd:Boolean);
  begin
    var One:=MatchEpisodeSegments(Windows[0],Windows[1],ShouldStop);
    var Two:=MatchEpisodeSegments(Windows[0],Windows[2],ShouldStop);
    if not One.Found or not Two.Found then Exit;
    var Start:=Max(One.StartA,Two.StartA);var Finish:=Min(One.EndA,Two.EndA);
    if (Finish-Start<MinCommonSeconds) or
      ((Finish-Start)*10<8*Min(One.EndA-One.StartA,Two.EndA-Two.StartA)) then Exit;
    for var I:=0 to 2 do
    begin
      var Shift:=0;if I=1 then Shift:=One.StartB-One.StartA else if I=2 then Shift:=Two.StartB-Two.StartA;
      if AtEnd then
      begin
        Episodes[I].Rule.OutroDurationMS:=Episodes[I].DurationMS-Int64(TailStarts[I]+Start+Shift)*1000;
        Episodes[I].Rule.OutroTailMS:=Max(Int64(0),Episodes[I].DurationMS-Int64(TailStarts[I]+Finish+Shift)*1000);
      end
      else
      begin
        Episodes[I].Rule.IntroStartMS:=Int64(Start+Shift)*1000;
        Episodes[I].Rule.IntroEndMS:=Int64(Finish+Shift)*1000;
      end;
      Episodes[I].Confidence:=Min(One.Confidence,Two.Confidence);
    end;
  end;
begin
  Result:=False;Episodes:=nil;ErrorText:='';
  ShouldStop:=function:Boolean
    begin Result:=(Assigned(Cancel) and Cancel()) or MediaWorkShouldYield(mwExport);end;
  if not ResolveMediaToolRuntime(Runtime,ErrorText) then Exit;
  if not TryAcquireMediaWork(mwExport,Lease) then
  begin ErrorText:='Fingerprint analysis is deferred while playback or another decoder job has priority.';Exit;end;
  try
    var Paths:=CandidateEpisodes(TPath.GetFullPath(CurrentPath),Cancel);
    if Length(Paths)<>3 then
    begin ErrorText:='Keep three distinct named episodes of this series in the same folder for automatic comparison.';Exit;end;
    SetLength(Episodes,3);
    for var I:=0 to 2 do
    begin
      if ShouldStop() then begin ErrorText:='Analysis stopped to protect playback or honour cancellation.';Exit;end;
      var Info:TMediaToolProbeInfo;var Video:TMediaToolStream;var Size,Modified:Int64;
      if not ReadMediaFileIdentity(Paths[I],Episodes[I].FileKey,Size,Modified) or
        not ProbeMediaTool(Runtime,Paths[I],ShouldStop,Info,ErrorText) or
        (Info.DurationMS<120000) or (Info.DurationMS>86400000) then
      begin if ErrorText='' then ErrorText:='The episode identity or duration is unavailable.';Exit;end;
      if not Info.FirstPlayableVideo(Video) then
      begin ErrorText:='The episode does not contain a playable video stream.';Exit;end;
      Episodes[I].Path:=Paths[I];Episodes[I].DurationMS:=Info.DurationMS;
      var Seconds:=Min(MaxFrames,Integer(Info.DurationMS div 3000));
      TailStarts[I]:=Max(0,Integer(Info.DurationMS div 1000)-Seconds);
      if not ReadFingerprints(Runtime,Paths[I],Video.Index,0,Seconds,ShouldStop,Opening[I],ErrorText) or
        not ReadFingerprints(Runtime,Paths[I],Video.Index,TailStarts[I],Seconds,ShouldStop,Ending[I],ErrorText) then Exit;
      var AfterKey:string;
      if not ReadMediaFileIdentity(Paths[I],AfterKey,Size,Modified) or (AfterKey<>Episodes[I].FileKey) then
      begin ErrorText:='An episode changed during analysis. No markers were saved.';Exit;end;
    end;
    // Episode one may change while episodes two and three are being decoded.
    // Revalidate the whole comparison immediately before deriving any markers.
    for var Item in Episodes do
    begin
      var CurrentKey:string;var Size,Modified:Int64;
      if ShouldStop() or not ReadMediaFileIdentity(Item.Path,CurrentKey,Size,Modified) or
        (CurrentKey<>Item.FileKey) then
      begin ErrorText:='An episode changed during comparison. No markers were saved.';Exit;end;
    end;
    ApplyAgreement(Opening,False);ApplyAgreement(Ending,True);
    for var Item in Episodes do
      if not ValidSeriesSkipRule(Item.Rule,Item.DurationMS) then
      begin ErrorText:='The detected ranges are not safe to apply.';Exit;end;
    if (Episodes[0].Rule.IntroEndMS=0) and (Episodes[0].Rule.OutroDurationMS=0) then
    begin ErrorText:='No sufficiently consistent opening or ending was found across the three episodes.';Exit;end;
    Result:=not ShouldStop();
    if not Result then ErrorText:='Analysis was cancelled before committing markers.';
  finally Lease:=nil;if not Result then Episodes:=nil;end;
end;

function SegmentDB:string;
begin Result:=PlayerDataPath('library'+PathDelim+'episode-segments.sqlite');end;

procedure StoreDetectedEpisodeSegments(const Episodes:TArray<TDetectedEpisodeSegments>;const Cancel:TFunc<Boolean>);
begin
  if (Length(Episodes)=0) or (Length(Episodes)>3) then raise EArgumentException.Create('Invalid analysis result');
  // Validate again at the persistence boundary, outside the SQLite write lock.
  for var Item in Episodes do
  begin
    var CurrentKey:string;var Size,Modified:Int64;
    if (Assigned(Cancel) and Cancel()) or not ReadMediaFileIdentity(Item.Path,CurrentKey,Size,Modified) or
      (CurrentKey<>Item.FileKey) then raise Exception.Create('Episode changed before saving its detected markers.');
  end;
  var Path:=SegmentDB;ForceDirectories(ExtractFileDir(Path));
  var DB:=TSQLiteConnection.Create(Path,Cancel);
  try
    DB.SetTimeLimitMS(1500);DB.Exec(SegmentSchema);DB.BeginWrite;
    try
      var Stmt:=DB.Prepare('INSERT OR REPLACE INTO episode_segments VALUES(?1,?2,?3,?4,?5,?6,?7,?8)');
      try
        for var Item in Episodes do
        begin
          if (Length(Item.FileKey)<>64) or not ValidSeriesSkipRule(Item.Rule,Item.DurationMS) or
            (Item.Confidence<940) then raise EArgumentException.Create('Unverified episode segment');
          Stmt.BindText(1,Item.FileKey);Stmt.BindInt64(2,Item.Rule.IntroStartMS);
          Stmt.BindInt64(3,Item.Rule.IntroEndMS);Stmt.BindInt64(4,Item.Rule.OutroDurationMS);
          Stmt.BindInt64(5,Item.Rule.OutroTailMS);Stmt.BindInt64(6,Item.DurationMS);
          Stmt.BindInt64(7,Item.Confidence);Stmt.BindInt64(8,DateTimeToUnix(Now,False));
          Stmt.Execute;Stmt.Reset;
        end;
      finally Stmt.Free;end;
      DB.Exec('DELETE FROM episode_segments WHERE file_key IN (SELECT file_key FROM episode_segments ORDER BY analyzed DESC,file_key LIMIT -1 OFFSET 4096)');
      DB.Commit;
    except DB.Rollback;raise;end;
  finally DB.Free;end;
end;

function ReadDetectedEpisodeSegments(const FileKey:string;out Rule:TSeriesSkipRule):Boolean;
begin
  Result:=False;Rule:=Default(TSeriesSkipRule);
  if (Length(FileKey)<>64) or not TFile.Exists(SegmentDB) then Exit;
  try
    var DB:=TSQLiteConnection.Create(SegmentDB,nil,True,False);
    try
      DB.SetTimeLimitMS(250);
      var Stmt:=DB.Prepare('SELECT intro_start,intro_end,outro_start_from_end,outro_tail,duration,confidence FROM episode_segments WHERE file_key=?1');
      try
        Stmt.BindText(1,FileKey);if not Stmt.Step then Exit;
        Rule.IntroStartMS:=Stmt.ColumnInt64(0);Rule.IntroEndMS:=Stmt.ColumnInt64(1);
        Rule.OutroDurationMS:=Stmt.ColumnInt64(2);Rule.OutroTailMS:=Stmt.ColumnInt64(3);
        Result:=(Stmt.ColumnInt64(5)>=940) and ValidSeriesSkipRule(Rule,Stmt.ColumnInt64(4));
        if not Result then Rule:=Default(TSeriesSkipRule);
      finally Stmt.Free;end;
    finally DB.Free;end;
  except Rule:=Default(TSeriesSkipRule);Result:=False;end;
end;

procedure DeleteDetectedEpisodeSegments(const FileKey:string);
begin
  if (Length(FileKey)<>64) or not TFile.Exists(SegmentDB) then Exit;
  var DB:=TSQLiteConnection.Create(SegmentDB);
  try
    DB.SetTimeLimitMS(1000);
    var Stmt:=DB.Prepare('DELETE FROM episode_segments WHERE file_key=?1');
    try Stmt.BindText(1,FileKey);Stmt.Execute;finally Stmt.Free;end;
  finally DB.Free;end;
end;

end.
