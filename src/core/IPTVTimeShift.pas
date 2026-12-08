unit IPTVTimeShift;

{$POINTERMATH ON}

interface

uses System.SysUtils, LibVLC, IPTVPlaybackCore, SeekPreviewModel;

type
  TTimeShiftSnapshot = record
    BufferedBytes, WindowMilliseconds:Int64;
    WindowStartMS, WindowEndMS:Int64; // absolute monotonic ring timeline, not wall clock
    CanSeek, Finished:Boolean;
    ErrorCode:string;
  end;
  ITimeShiftPlayback = interface
    ['{B2779D74-DCA8-4114-A119-7039F286E6F4}']
    function Media:Plibvlc_media_t;
    procedure Cancel;
    function WindowExpired:Boolean;
    // PlayerTimeMS: LibVLC time of this timeshift media (<0 = unknown).
    function DelayMilliseconds(PlayerTimeMS:Int64=-1):Int64;
  end;
  IIPTVTimeShiftSession = interface
    ['{62C9D85D-9A81-43EB-90D2-8A5E5082D975}']
    function Snapshot:TTimeShiftSnapshot;
    function InputStopped:Boolean;
    function CreatePlayback(Instance:Plibvlc_instance_t; DelayMilliseconds:Int64):ITimeShiftPlayback;
    // Worker-only: an owned finite snapshot of already received bytes. No upstream request.
    function CreatePreviewInput(TargetTimeMS:Int64; const Cancel:TFunc<Boolean>):ISeekPreviewInput;
    procedure Cancel;
  end;

// On-demand HTTP/HLS ingest or native UDP/RTSP stream-copy TS production. One upstream
// operation at a time and bounded disk storage, with no full-playlist buffer.
// Stop the old network player BEFORE starting. Transfer its existing source
// lease here; do not open a second provider stream or acquire another lease.
// Retain the returned playback interface until its native player is stopped.
// Call Playback.Cancel BEFORE libvlc_media_player_stop (unblocks Read callback).
// Local seeks replace ONLY the local playback; Session.Cancel stops ingestion.
function StartIPTVTimeShift(const URL,Directory:string; const Options:TArray<string>;
  const Lease:IIPTVConnectionLease; MaximumBytes:Int64=256*Int64(1024)*1024;
  HLS:Boolean=False):IIPTVTimeShiftSession;

{$IFDEF IPTV_CORE_FIXTURES}
// Compiled only by the dedicated Windows QA target, excluded from the product.
function RunTimeShiftStoreFixture(const Directory:string):Integer;
{$ENDIF}

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.IOUtils, System.Math,
  System.Generics.Collections, System.Net.HttpClient, System.Net.URLClient,
  System.StrUtils, System.RegularExpressions, IPTVProviders, IPTVCatalogSupport,
  IPTVHLSDownload, IPTVHLSIngest, IPTVMuxProducer, IPTVHLSRemux;

const SegmentBytes=188*21845; MinimumReserve:Int64=64*Int64(1024)*1024;
  MaximumRingBytes:Int64=2*Int64(1024)*1024*1024;

type
  TTimeShiftSegment=record
    Path:string;
    First,Bytes:Int64;
  end;
  TTimeShiftPoint=record
    Offset,TimeMS:Int64;
    Epoch:Cardinal;
  end;
  ITimeShiftStore=interface
    ['{037B3EB5-0B46-4C24-9E93-3670F22DE848}']
    procedure Append(const Buffer;Count:Integer);
    function IngestDirectory:string;
    procedure CleanAbandoned;
    function ReadAt(Position:Int64;Buffer:Pointer;Maximum:Integer;out Expired:Boolean):Integer;
    function PositionForDelay(DelayMS:Int64;out Position:Int64;out Prefix:TBytes):Boolean;
    function CreatePreviewInput(TargetTimeMS:Int64; const Cancel:TFunc<Boolean>):ISeekPreviewInput;
    function CanReadPosition(Position:Int64;out Expired:Boolean):Boolean;
    function Snapshot:TTimeShiftSnapshot;
    function LagAt(Position:Int64):Int64;
    procedure Finish(const ErrorCode:string);
    procedure Cancel;
    procedure Wake;
    function Cancelled:Boolean;
    procedure WaitForData;
  end;
  TTimeShiftStore=class(TInterfacedObject,ITimeShiftStore)
  private
    FLock:TCriticalSection;
    FChanged:TEvent;
    FDirectory:string;
    FDirectoryLease:THandle;
    FSegments:TList<TTimeShiftSegment>;
    FPoints:TList<TTimeShiftPoint>;
    FWriter:TFileStream;
    FMaximum,FNextOffset,FFloor,FTimeMS,FTicks,FLastPCR,FIndexTime:Int64;
    FHasPCR,FFinished:Boolean;
    FEpoch:Cardinal;
    FStop:Integer;
    FError:string;
    FSegmentNumber:UInt64;
    FPAT,FPMT:TBytes;
    FPMTPID,FPCRPID:Integer;
    procedure AddSegment;
    procedure InspectPacket(Packet:PByte;Offset:Int64);
  public
    constructor Create(const Directory:string;Maximum:Int64);
    destructor Destroy;override;
    procedure Append(const Buffer;Count:Integer);
    function IngestDirectory:string;
    procedure CleanAbandoned;
    function ReadAt(Position:Int64;Buffer:Pointer;Maximum:Integer;out Expired:Boolean):Integer;
    function PositionForDelay(DelayMS:Int64;out Position:Int64;out Prefix:TBytes):Boolean;
    function CreatePreviewInput(TargetTimeMS:Int64; const Cancel:TFunc<Boolean>):ISeekPreviewInput;
    function CanReadPosition(Position:Int64;out Expired:Boolean):Boolean;
    function Snapshot:TTimeShiftSnapshot;
    function LagAt(Position:Int64):Int64;
    procedure Finish(const ErrorCode:string);
    procedure Cancel;
    procedure Wake;
    function Cancelled:Boolean;
    procedure WaitForData;
  end;
  TTimeShiftHTTPStream=class(TStream)
  private
    FStore:ITimeShiftStore;
    FBuffer:array[0..188*257-1] of Byte;
    FUsed,FScanned:Integer;
    FLocked:Boolean;
    FReceived:Int64;
    FStarted:UInt64;
    FTimedOut:Boolean;
  public
    constructor Create(const Store:ITimeShiftStore);
    function Read(var Buffer;Count:Longint):Longint;override;
    function Write(const Buffer;Count:Longint):Longint;override;
    function Seek(const Offset:Int64;Origin:TSeekOrigin):Int64;override;
    procedure Receive(const Sender:TObject;ContentLength,ReadCount:Int64;var Abort:Boolean);
  end;
  TTimeShiftPlayback=class;
  TTimeShiftCursor=class
    Owner:ITimeShiftPlayback;
    Store:ITimeShiftStore;
    Parent:TTimeShiftPlayback;
    Position:Int64;
    Prefix:TBytes;
    PrefixAt:Integer;
  end;
  TReleaseMedia=procedure(Media:Plibvlc_media_t);cdecl;
  TTimeShiftPlayback=class(TInterfacedObject,ITimeShiftPlayback)
  private
    FStore:ITimeShiftStore;
    FMedia:Plibvlc_media_t;
    FModule:HMODULE;
    FRelease:TReleaseMedia;
    FPosition:Int64;
    FPrefix:TBytes;
    FStop,FExpired:Integer;
    FReadPosition:Int64;
    FStartLag,FStartLiveMS:Int64;
    FPositionLock:TCriticalSection;
  public
    constructor Create(const Store:ITimeShiftStore;Instance:Plibvlc_instance_t;DelayMS:Int64);
    destructor Destroy;override;
    function Media:Plibvlc_media_t;
    procedure Cancel;
    function WindowExpired:Boolean;
    function DelayMilliseconds(PlayerTimeMS:Int64=-1):Int64;
  end;
  TTimeShiftSession=class(TInterfacedObject,IIPTVTimeShiftSession)
  private
    FStore:ITimeShiftStore;
    FLease:IIPTVConnectionLease;
    FInputStopped:Integer;
  public
    constructor Create(const Directory:string;Maximum:Int64;const Lease:IIPTVConnectionLease);
    destructor Destroy;override;
    procedure Start(const URL:string;const Options:TArray<string>;HLS:Boolean);
    function Snapshot:TTimeShiftSnapshot;
    function InputStopped:Boolean;
    function CreatePlayback(Instance:Plibvlc_instance_t;DelayMilliseconds:Int64):ITimeShiftPlayback;
    function CreatePreviewInput(TargetTimeMS:Int64; const Cancel:TFunc<Boolean>):ISeekPreviewInput;
    procedure Cancel;
  end;

constructor TTimeShiftStore.Create(const Directory:string;Maximum:Int64);
begin
  inherited Create;FDirectoryLease:=INVALID_HANDLE_VALUE;
  if not TPath.IsPathRooted(Directory) or (Maximum<32*Int64(1024)*1024) or (Maximum>MaximumRingBytes) then
    raise EArgumentException.Create('Invalid timeshift directory or disk budget.');
  FLock:=TCriticalSection.Create;FChanged:=TEvent.Create(nil,True,False,'');
  FSegments:=TList<TTimeShiftSegment>.Create;FPoints:=TList<TTimeShiftPoint>.Create;
  FDirectory:=TPath.Combine(Directory,'session-'+TGUID.NewGuid.ToString.Replace('{','').Replace('}',''));
  FMaximum:=(Maximum div SegmentBytes)*SegmentBytes;FPMTPID:=-1;FPCRPID:=-1;FIndexTime:=-1000;
  TDirectory.CreateDirectory(FDirectory);
  FDirectoryLease:=CreateFile(PChar(TPath.Combine(FDirectory,'.lease')),GENERIC_READ or GENERIC_WRITE,
    FILE_SHARE_READ,nil,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,0);
  if FDirectoryLease=INVALID_HANDLE_VALUE then RaiseLastOSError;
end;

destructor TTimeShiftStore.Destroy;
begin
  FWriter.Free;
  if FSegments<>nil then
    for var Segment in FSegments do try TFile.Delete(Segment.Path);except end;
  if FDirectoryLease<>INVALID_HANDLE_VALUE then CloseHandle(FDirectoryLease);
  try
    if (FDirectory<>'') and TDirectory.Exists(FDirectory) then
    begin
      if TFile.Exists(TPath.Combine(FDirectory,'.lease')) then TFile.Delete(TPath.Combine(FDirectory,'.lease'));
      TDirectory.Delete(FDirectory,False);
    end;
  except end;
  FPoints.Free;FSegments.Free;FChanged.Free;FLock.Free;inherited;
end;

procedure TTimeShiftStore.CleanAbandoned;
var Search,Files:TSearchRec;Examined:Integer;
begin
  // Run only on the ingest worker. Stale directories are identified by the
  // private namespace and an exclusive lock acquisition, never age guessing.
  // No recursion, reparse points, unknown filenames or active stores are removed.
  var Root:=ExtractFileDir(FDirectory);Examined:=0;
  if FindFirst(TPath.Combine(Root,'session-*'),faDirectory,Search)<>0 then Exit;
  try
    repeat
      if Cancelled then Exit;
      Inc(Examined);if Examined>64 then Break;
      if ((Search.Attr and faDirectory)=0) or ((Search.FindData.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT)<>0) or
        not TRegEx.IsMatch(Search.Name,'\Asession-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z') then Continue;
      var Path:=TPath.Combine(Root,Search.Name);if SameText(Path,FDirectory) then Continue;
      var LockPath:=TPath.Combine(Path,'.lease');
      var Lock:=CreateFile(PChar(LockPath),GENERIC_READ or GENERIC_WRITE,0,nil,OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT,0);
      if Lock=INVALID_HANDLE_VALUE then Continue;
      try
        if FindFirst(TPath.Combine(Path,'*.ts'),faAnyFile,Files)=0 then
        try
          var Count:=0;
          repeat
            Inc(Count);if Count>1024 then Break;
            if ((Files.Attr and faDirectory)=0) and
              ((Files.FindData.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT)=0) and
              (TRegEx.IsMatch(Files.Name,'\A[0-9]{1,20}\.ts\z') or
               TRegEx.IsMatch(Files.Name,'\Apreview-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.ts\z') or (Files.Name='incoming.ts')) then
              try TFile.Delete(TPath.Combine(Path,Files.Name));except end;
          until FindNext(Files)<>0;
        finally System.SysUtils.FindClose(Files);end;
      finally CloseHandle(Lock);end;
      try TFile.Delete(LockPath);TDirectory.Delete(Path,False);except end;
    until FindNext(Search)<>0;
  finally System.SysUtils.FindClose(Search);end;
end;

procedure TTimeShiftStore.AddSegment;
begin
  FreeAndNil(FWriter);
  while (FSegments.Count>0) and (FNextOffset-FFloor+SegmentBytes>FMaximum) do
  begin
    var Old:=FSegments[0];
    TFile.Delete(Old.Path);FFloor:=Old.First+Old.Bytes;FSegments.Delete(0);
  end;
  while (FPoints.Count>0) and (FPoints[0].Offset<FFloor) do FPoints.Delete(0);
  var Available,Total:Int64;
  if not GetDiskFreeSpaceEx(PChar(FDirectory),Available,Total,nil) or (Available<SegmentBytes+MinimumReserve) then
    raise EStreamError.Create('timeshift-disk-low');
  Inc(FSegmentNumber);var Segment:=Default(TTimeShiftSegment);
  Segment.Path:=TPath.Combine(FDirectory,IntToStr(FSegmentNumber)+'.ts');Segment.First:=FNextOffset;
  // fmCreate ignores sharing flags in Delphi: create/close first, then reopen
  // with explicit sharing so local LibVLC readers can read the growing segment.
  var Empty:=TFileStream.Create(Segment.Path,fmCreate);Empty.Free;
  FWriter:=TFileStream.Create(Segment.Path,fmOpenReadWrite or fmShareDenyNone);FSegments.Add(Segment);
end;

procedure TTimeShiftStore.InspectPacket(Packet:PByte;Offset:Int64);
begin
  if (Packet[0]<>$47) or ((Packet[1] and $80)<>0) or ((Packet[3] and $30)=0) or
    (((Packet[3] and $20)<>0) and (Packet[4]>183)) then raise EStreamError.Create('timeshift-invalid-ts');
  if (Packet[3] and $C0)<>0 then raise EStreamError.Create('timeshift-scrambled-ts');
  var PID:=((Packet[1] and $1F) shl 8) or Packet[2];
  if ((Packet[1] and $40)<>0) and ((Packet[3] and $10)<>0) then
  begin
    var At:=4;if (Packet[3] and $20)<>0 then At:=5+Packet[4];
    if At<188 then
    begin
      At:=At+1+Packet[At];
      if (PID=0) and (At+12<188) and (Packet[At]=0) then
      begin
        var Length:=3+((Packet[At+1] and $0F) shl 8)+Packet[At+2];
        if (Length>=16) and (At+Length<=188) then
        begin
          var Entries:=At+8;var Programs:=0;var SelectedPID:=-1;
          while Entries+4<=At+Length-4 do
          begin
            var ProgramNumber:=(Packet[Entries] shl 8) or Packet[Entries+1];
            if ProgramNumber<>0 then
            begin Inc(Programs);SelectedPID:=((Packet[Entries+2] and $1F) shl 8) or Packet[Entries+3];end;
            Inc(Entries,4);
          end;
          if Programs>1 then raise EStreamError.Create('timeshift-multiple-programmes-unsupported');
          if Programs=1 then
          begin
            if (FPMTPID>=0) and (SelectedPID<>FPMTPID) then
              raise EStreamError.Create('timeshift-programme-change-unsupported');
            FPMTPID:=SelectedPID;SetLength(FPAT,188);Move(Packet^,FPAT[0],188);
          end;
        end;
      end
      else if (PID=FPMTPID) and (At+12<188) and (Packet[At]=2) then
      begin
        var SectionLength:=3+((Packet[At+1] and $0F) shl 8)+Packet[At+2];
        if (SectionLength<16) or (At+SectionLength>188) then
          raise EStreamError.Create('timeshift-spanning-programme-table-unsupported');
        var PCRPID:=((Packet[At+8] and $1F) shl 8) or Packet[At+9];
        if (FPCRPID>=0) and (PCRPID<>FPCRPID) then
          raise EStreamError.Create('timeshift-programme-change-unsupported');
        FPCRPID:=PCRPID;
        SetLength(FPMT,188);Move(Packet^,FPMT[0],188);
      end;
    end;
  end;
  if (PID<>FPCRPID) or ((Packet[3] and $20)=0) or (Packet[4]<7) or (Packet[4]>183) or
    ((Packet[5] and $10)=0) then Exit;
  var PCR: Int64:=(Int64(Packet[6]) shl 25) or (Int64(Packet[7]) shl 17) or
    (Int64(Packet[8]) shl 9) or (Int64(Packet[9]) shl 1) or (Packet[10] shr 7);
  if FHasPCR then
  begin
    var Delta:=PCR-FLastPCR;
    if Delta<-(Int64(1) shl 32) then Inc(Delta,Int64(1) shl 33);
    if ((Packet[5] and $80)<>0) or (Delta<0) or (Delta>90*30000) then
      begin Inc(FTicks,90);Inc(FEpoch);end // rebase; preview snapshots never cross a PCR discontinuity.
    else Inc(FTicks,Delta);
    FTimeMS:=FTicks div 90; // retain fractional milliseconds across PCR samples.
  end;
  FHasPCR:=True;FLastPCR:=PCR;
  if (FTimeMS-FIndexTime>=1000) or (FPoints.Count=0) then
  begin
    if FPoints.Count>=36000 then FPoints.Delete(0);
    var Point:=Default(TTimeShiftPoint);Point.Offset:=Offset;Point.TimeMS:=FTimeMS;Point.Epoch:=FEpoch;
    FPoints.Add(Point);FIndexTime:=FTimeMS;
  end;
end;

procedure TTimeShiftStore.Append(const Buffer;Count:Integer);
begin
  if (Count<=0) or (Count mod 188<>0) then raise EStreamError.Create('timeshift-invalid-packet-boundary');
  if Cancelled then raise EAbort.Create('timeshift-cancelled');
  FLock.Enter;
  try
    var Bytes:=PByte(@Buffer);var Remaining:=Count;
    while Remaining>0 do
    begin
      if Cancelled then raise EAbort.Create('timeshift-cancelled');
      if (FWriter=nil) or (FWriter.Size>=SegmentBytes) then AddSegment;
      var Chunk:=Min(Remaining,Integer(SegmentBytes-FWriter.Size));Chunk:=(Chunk div 188)*188;
      for var I:=0 to Chunk div 188-1 do InspectPacket(Bytes+I*188,FNextOffset+I*188);
      FWriter.WriteBuffer(Bytes^,Chunk);Inc(FNextOffset,Chunk);
      var Segment:=FSegments[FSegments.Count-1];Inc(Segment.Bytes,Chunk);FSegments[FSegments.Count-1]:=Segment;
      Inc(Bytes,Chunk);Dec(Remaining,Chunk);
    end;
    FChanged.SetEvent;
  finally FLock.Leave;end;
end;

function TTimeShiftStore.IngestDirectory:string;
begin Result:=FDirectory;end;

function TTimeShiftStore.ReadAt(Position:Int64;Buffer:Pointer;Maximum:Integer;out Expired:Boolean):Integer;
begin
  Result:=0;Expired:=False;
  FLock.Enter;
  try
    if Cancelled then Exit(-1);
    if Position<FFloor then begin Expired:=True;Exit(-1);end;
    if Position>=FNextOffset then
    begin
      if FFinished then Exit(0);
      FChanged.ResetEvent;Exit(-2);
    end;
    for var Segment in FSegments do
      if (Position>=Segment.First) and (Position<Segment.First+Segment.Bytes) then
      begin
        var Input:=TFileStream.Create(Segment.Path,fmOpenRead or fmShareDenyNone);
        try
          Input.Position:=Position-Segment.First;
          Result:=Input.Read(Buffer^,Min(Maximum,Integer(Segment.Bytes-Input.Position)));
        finally Input.Free;end;
        Exit;
      end;
    Result:=-1;
  finally FLock.Leave;end;
end;

function TTimeShiftStore.CanReadPosition(Position:Int64;out Expired:Boolean):Boolean;
begin
  FLock.Enter;
  try
    Expired:=Position<FFloor;
    Result:=not Cancelled and not Expired and (Position<=FNextOffset);
  finally FLock.Leave;end;
end;

function TTimeShiftStore.PositionForDelay(DelayMS:Int64;out Position:Int64;out Prefix:TBytes):Boolean;
begin
  Result:=False;Position:=0;Prefix:=nil;
  FLock.Enter;
  try
    if Cancelled or (FPoints.Count<2) or (Length(FPAT)<>188) or (Length(FPMT)<>188) then Exit;
    var Wanted:=FTimeMS-Max(Int64(0),DelayMS);var Selected:=0;
    for var I:=0 to FPoints.Count-1 do
      if FPoints[I].TimeMS<=Wanted then Selected:=I else Break;
    Position:=FPoints[Selected].Offset;Prefix:=FPAT+FPMT;Result:=True;
  finally FLock.Leave;end;
end;

type
  TTimeShiftPreviewInput=class(TInterfacedObject,ISeekPreviewInput)
  private
    FOwner:ITimeShiftStore;
    FPath,FIdentity:string;
    FPositionMS,FFirstOffset:Int64;
  public
    constructor Create(const Owner:ITimeShiftStore;const FileName,Key:string;AtMS,FirstOffset:Int64);
    destructor Destroy;override;
    function Path:string;
    function PositionMS:Int64;
    function Identity:string;
    function StillValid:Boolean;
  end;

constructor TTimeShiftPreviewInput.Create(const Owner:ITimeShiftStore;
  const FileName,Key:string;AtMS,FirstOffset:Int64);
begin inherited Create;FOwner:=Owner;FPath:=FileName;FIdentity:=Key;FPositionMS:=AtMS;FFirstOffset:=FirstOffset;end;
destructor TTimeShiftPreviewInput.Destroy;
begin
  try if FPath<>'' then TFile.Delete(FPath);except end;
  FOwner:=nil;inherited;
end;
function TTimeShiftPreviewInput.Path:string;
begin Result:=FPath;end;
function TTimeShiftPreviewInput.PositionMS:Int64;
begin Result:=FPositionMS;end;
function TTimeShiftPreviewInput.Identity:string;
begin Result:=FIdentity;end;
function TTimeShiftPreviewInput.StillValid:Boolean;
var Expired:Boolean;
begin Result:=(FOwner<>nil) and FOwner.CanReadPosition(FFirstOffset,Expired) and not Expired;end;

function TTimeShiftStore.CreatePreviewInput(TargetTimeMS:Int64;
  const Cancel:TFunc<Boolean>):ISeekPreviewInput;
const MaximumPreviewBytes=16*1024*1024;
var First,Last,AtMS:Int64;Epoch:Cardinal;Prefix,Buffer:TBytes;
  FileName,Key:string;Output:TFileStream;Started:UInt64;Expired:Boolean;
  function Stop:Boolean;
  begin Result:=Cancelled or (Assigned(Cancel) and Cancel()) or
    (GetTickCount64-Started>=3000);end;
begin
  Result:=nil;First:=-1;Last:=-1;AtMS:=0;Started:=GetTickCount64;
  Output:=nil;FileName:='';
  // Capture only index/metadata while holding the ingest lock. Disk copying is
  // chunked through ReadAt, so each lock hold is bounded to one 64 KiB read.
  FLock.Enter;
  try
    if Cancelled or (FPoints.Count<2) or (Length(FPAT)<>188) or (Length(FPMT)<>188) or
      (TargetTimeMS<FPoints[0].TimeMS) or (TargetTimeMS>FTimeMS) then Exit;
    var Selected:=-1;
    for var I:=0 to FPoints.Count-1 do
      if FPoints[I].TimeMS<=TargetTimeMS then Selected:=I else Break;
    if Selected<0 then Exit;
    Epoch:=FPoints[Selected].Epoch;
    // Current PAT/PMT may have changed at a discontinuity. Do not guess the
    // decode configuration of an older epoch from the current tables.
    if Epoch<>FEpoch then Exit;
    var Start:=Selected;
    while (Start>0) and (FPoints[Start-1].Epoch=Epoch) and
      (FPoints[Start-1].TimeMS>=TargetTimeMS-4000) do Dec(Start);
    First:=FPoints[Start].Offset;AtMS:=TargetTimeMS-FPoints[Start].TimeMS;
    Last:=FNextOffset;
    for var I:=Selected+1 to FPoints.Count-1 do
      if (FPoints[I].Epoch<>Epoch) or (FPoints[I].TimeMS>TargetTimeMS+3000) then
      begin Last:=FPoints[I].Offset;Break;end;
    if (First<FFloor) or (Last<=First) or (Last-First>MaximumPreviewBytes-376) then Exit;
    Prefix:=Copy(FPAT)+Copy(FPMT);
    Key:=FDirectory+'|'+IntToStr(First)+'|'+IntToStr(Last)+'|'+IntToStr(TargetTimeMS);
  finally FLock.Leave;end;
  if Stop then Exit;
  try
    try
      FileName:=TPath.Combine(FDirectory,'preview-'+TGUID.NewGuid.ToString.Replace('{','').Replace('}','')+'.ts');
      var Handle:=CreateFile(PChar(FileName),GENERIC_WRITE,FILE_SHARE_READ,nil,
        CREATE_NEW,FILE_ATTRIBUTE_TEMPORARY,0);
      if Handle=INVALID_HANDLE_VALUE then Exit;
      CloseHandle(Handle);
      Output:=TFileStream.Create(FileName,fmOpenWrite or fmShareDenyWrite);
      Output.WriteBuffer(Prefix[0],Length(Prefix));SetLength(Buffer,188*348);
      var Position:=First;
      while Position<Last do
      begin
        if Stop then Exit;
        var Count:=ReadAt(Position,@Buffer[0],Integer(Min(Int64(Length(Buffer)),Last-Position)),Expired);
        if Expired or (Count<=0) or (Count mod 188<>0) then Exit;
        Output.WriteBuffer(Buffer[0],Count);Inc(Position,Count);
      end;
      FreeAndNil(Output);
      // A ring overwrite while copying invalidates the whole image request.
      if Stop or not CanReadPosition(First,Expired) or Expired then Exit;
      Result:=TTimeShiftPreviewInput.Create(Self,FileName,Key,AtMS,First);FileName:='';
    except Result:=nil;end;
  finally
    Output.Free;
    if FileName<>'' then try TFile.Delete(FileName);except end;
  end;
end;

function TTimeShiftStore.Snapshot:TTimeShiftSnapshot;
begin
  Result:=Default(TTimeShiftSnapshot);FLock.Enter;
  try
    Result.BufferedBytes:=FNextOffset-FFloor;Result.Finished:=FFinished or Cancelled;
    Result.ErrorCode:=FError;Result.CanSeek:=(FPoints.Count>=2) and (Length(FPAT)=188) and (Length(FPMT)=188);
    Result.WindowEndMS:=FTimeMS;
    if FPoints.Count>0 then
    begin Result.WindowStartMS:=FPoints[0].TimeMS;Result.WindowMilliseconds:=FTimeMS-FPoints[0].TimeMS;end;
  finally FLock.Leave;end;
end;

function TTimeShiftStore.LagAt(Position:Int64):Int64;
begin
  Result:=0;FLock.Enter;
  try
    for var I:=FPoints.Count-1 downto 0 do
      if FPoints[I].Offset<=Position then Exit(Max(Int64(0),FTimeMS-FPoints[I].TimeMS));
    if FPoints.Count>0 then Result:=Max(Int64(0),FTimeMS-FPoints[0].TimeMS);
  finally FLock.Leave;end;
end;
procedure TTimeShiftStore.Finish(const ErrorCode:string);
begin
  FLock.Enter;try FFinished:=True;FError:=ErrorCode;FreeAndNil(FWriter);FChanged.SetEvent;
  finally FLock.Leave;end;
end;
procedure TTimeShiftStore.Cancel;
begin InterlockedExchange(FStop,1);FChanged.SetEvent;end;
procedure TTimeShiftStore.Wake;
begin FChanged.SetEvent;end;
function TTimeShiftStore.Cancelled:Boolean;
begin Result:=InterlockedCompareExchange(FStop,0,0)<>0;end;
procedure TTimeShiftStore.WaitForData;
begin FChanged.WaitFor(50);end;

constructor TTimeShiftHTTPStream.Create(const Store:ITimeShiftStore);
begin inherited Create;FStore:=Store;FStarted:=GetTickCount64;end;
function TTimeShiftHTTPStream.Read(var Buffer;Count:Longint):Longint;
begin Result:=0;end;
function TTimeShiftHTTPStream.Seek(const Offset:Int64;Origin:TSeekOrigin):Int64;
begin
  if ((Offset=0) and (Origin in [soCurrent,soEnd])) or
    ((Origin=soBeginning) and (Offset=FReceived)) then Result:=FReceived
  else raise EStreamError.Create('timeshift-nonseekable-ingest');
end;
function TTimeShiftHTTPStream.Write(const Buffer;Count:Longint):Longint;
begin
  if Count<0 then raise EStreamError.Create('timeshift-invalid-write');
  Result:=Count;Inc(FReceived,Count);var Input:=PByte(@Buffer);var Remaining:=Count;
  while Remaining>0 do
  begin
    if FStore.Cancelled then raise EAbort.Create('timeshift-cancelled');
    var Take:=Min(Remaining,Length(FBuffer)-FUsed);Move(Input^,FBuffer[FUsed],Take);
    Inc(Input,Take);Dec(Remaining,Take);Inc(FUsed,Take);
    if not FLocked then
    begin
      while FUsed>=188*3 do
      begin
        if (FBuffer[0]=$47) and (FBuffer[188]=$47) and (FBuffer[376]=$47) then
        begin FLocked:=True;Break;end;
        Move(FBuffer[1],FBuffer[0],FUsed-1);Dec(FUsed);Inc(FScanned);
        if FScanned>188*32 then raise EStreamError.Create('timeshift-source-is-not-ts');
      end;
    end;
    if FLocked then
    begin
      var Complete:=(FUsed div 188)*188;
      if Complete>0 then
      begin
        FStore.Append(FBuffer[0],Complete);Dec(FUsed,Complete);
        if FUsed>0 then Move(FBuffer[Complete],FBuffer[0],FUsed);
      end;
    end;
  end;
end;
procedure TTimeShiftHTTPStream.Receive(const Sender:TObject;ContentLength,ReadCount:Int64;var Abort:Boolean);
begin
  Abort:=FStore.Cancelled;
  if not Abort and not FTimedOut and (GetTickCount64-FStarted>30000) and not FStore.Snapshot.CanSeek then
  begin FTimedOut:=True;FStore.Finish('timeshift-programme-timestamps-unavailable');Abort:=True;end;
end;

function TimeShiftOpen(Opaque:Pointer;Data:PPointer;Size:PLibVLCUInt64):Integer;cdecl;
begin
  Result:=-1;
  try
    var Owner:=TTimeShiftPlayback(Opaque);
    if (Owner=nil) or (Data=nil) or (Size=nil) or (InterlockedCompareExchange(Owner.FStop,0,0)<>0) then Exit;
    var Cursor:=TTimeShiftCursor.Create;
    Cursor.Parent:=Owner;Cursor.Owner:=Owner;Cursor.Store:=Owner.FStore;
    Cursor.Position:=Owner.FPosition;Cursor.Prefix:=Owner.FPrefix;
    Data^:=Cursor;Size^:=High(UInt64);Result:=0;
  except Result:=-1;end;
end;
function TimeShiftRead(Opaque:Pointer;Buffer:PByte;Length:NativeUInt):NativeInt;cdecl;
begin
  Result:=-1;
  try
    var Cursor:=TTimeShiftCursor(Opaque);
    if (Cursor=nil) or (Buffer=nil) then Exit;
    var Maximum:=Integer(Min(Length,NativeUInt(64*1024)));
    if Maximum=0 then Exit(0);
    if (InterlockedCompareExchange(Cursor.Parent.FStop,0,0)<>0) or Cursor.Store.Cancelled then Exit(-1);
    if Cursor.PrefixAt<System.Length(Cursor.Prefix) then
    begin
      Result:=Min(Maximum,System.Length(Cursor.Prefix)-Cursor.PrefixAt);
      Move(Cursor.Prefix[Cursor.PrefixAt],Buffer^,Result);Inc(Cursor.PrefixAt,Result);Exit;
    end;
    repeat
      if (InterlockedCompareExchange(Cursor.Parent.FStop,0,0)<>0) or Cursor.Store.Cancelled then Exit(-1);
      var Expired:Boolean;Result:=Cursor.Store.ReadAt(Cursor.Position,Buffer,Maximum,Expired);
      if Expired then InterlockedExchange(Cursor.Parent.FExpired,1);
      if Result<>-2 then
      begin
        if Result>0 then
        begin
          Inc(Cursor.Position,Result);Cursor.Parent.FPositionLock.Enter;
          try Cursor.Parent.FReadPosition:=Cursor.Position;finally Cursor.Parent.FPositionLock.Leave;end;
        end;
        Exit;
      end;
      Cursor.Store.WaitForData;
    until False;
  except Result:=-1;end;
end;
function TimeShiftSeek(Opaque:Pointer;Offset:UInt64):Integer;cdecl;
begin
  Result:=-1;
  try
    var Cursor:=TTimeShiftCursor(Opaque);
    if (Cursor=nil) or (InterlockedCompareExchange(Cursor.Parent.FStop,0,0)<>0) then Exit;
    var PrefixSize:=Length(Cursor.Prefix);var Position:=Cursor.Parent.FPosition;
    if Offset>UInt64(PrefixSize) then
    begin
      var Delta:=Offset-UInt64(PrefixSize);
      if Delta>UInt64(High(Int64)-Position) then Exit;
      Inc(Position,Int64(Delta));
    end;
    var Expired:Boolean;
    if not Cursor.Store.CanReadPosition(Position,Expired) then
    begin if Expired then InterlockedExchange(Cursor.Parent.FExpired,1);Exit;end;
    Cursor.Position:=Position;
    if Offset<UInt64(PrefixSize) then Cursor.PrefixAt:=Integer(Offset) else Cursor.PrefixAt:=PrefixSize;
    Cursor.Parent.FPositionLock.Enter;
    try Cursor.Parent.FReadPosition:=Position;finally Cursor.Parent.FPositionLock.Leave;end;
    Result:=0;
  except Result:=-1;end;
end;

procedure TimeShiftClose(Opaque:Pointer);cdecl;
begin try TTimeShiftCursor(Opaque).Free;except end;end;

constructor TTimeShiftPlayback.Create(const Store:ITimeShiftStore;Instance:Plibvlc_instance_t;DelayMS:Int64);
begin
  inherited Create;FStore:=Store;FPositionLock:=TCriticalSection.Create;
  if (Instance=nil) or not Assigned(libvlc_media_new_callbacks) or not Assigned(libvlc_media_release) then
    raise EInvalidOpException.Create('LibVLC custom media input is unavailable.');
  if not FStore.PositionForDelay(DelayMS,FPosition,FPrefix) then
    raise EInvalidOpException.Create('Timeshift is buffering programme tables and timestamps.');
  FReadPosition:=FPosition;FModule:=PinLibVLCModule;
  FStartLag:=FStore.LagAt(FPosition);
  var Start:=FStore.Snapshot;FStartLiveMS:=Start.WindowStartMS+Start.WindowMilliseconds;
  {$IFDEF QA_HOOK}TFile.AppendAllText(ExtractFilePath(ParamStr(0))+'qa_ts.txt','playback delayReq='+IntToStr(DelayMS)+' pos='+IntToStr(FPosition)+' lag='+IntToStr(FStore.LagAt(FPosition))+sLineBreak);{$ENDIF}
  if FModule=0 then raise EInvalidOpException.Create('LibVLC could not be retained.');
  FRelease:=libvlc_media_release;
  FMedia:=libvlc_media_new_callbacks(Instance,@TimeShiftOpen,@TimeShiftRead,@TimeShiftSeek,@TimeShiftClose,Self);
  if FMedia=nil then raise EInvalidOpException.Create('Timeshift player input could not be created.');
  // LibVLC3 custom input reports CAN_PAUSE only when seek_cb is non-nil.
  // This callback supports real local byte seeks, bounded by the retained ring.
  libvlc_media_add_option(FMedia,':demux=ts');
  libvlc_media_add_option(FMedia,':network-caching=250');
end;
destructor TTimeShiftPlayback.Destroy;
begin
  Cancel;
  if (FMedia<>nil) and Assigned(FRelease) then FRelease(FMedia);
  if FModule<>0 then FreeLibrary(FModule);
  FStore:=nil;FPositionLock.Free;inherited;
end;
function TTimeShiftPlayback.Media:Plibvlc_media_t;
begin Result:=FMedia;end;
procedure TTimeShiftPlayback.Cancel;
begin InterlockedExchange(FStop,1);if FStore<>nil then FStore.Wake;end;
function TTimeShiftPlayback.WindowExpired:Boolean;
begin Result:=InterlockedCompareExchange(FExpired,0,0)<>0;end;
function TTimeShiftPlayback.DelayMilliseconds(PlayerTimeMS:Int64):Int64;
begin
  FPositionLock.Enter;var Position:Int64;
  try Position:=FReadPosition;finally FPositionLock.Leave;end;
  // The read position runs ahead of the picture by LibVLC's prefetch/demux
  // buffers (many seconds on a high-bitrate TS), so it understates the delay.
  // Prefer start lag + live growth - played time; the read lag stays the floor.
  Result:=FStore.LagAt(Position);
  if PlayerTimeMS>=0 then
  begin
    var Now:=FStore.Snapshot;
    var Played:=FStartLag+(Now.WindowStartMS+Now.WindowMilliseconds-FStartLiveMS)-PlayerTimeMS;
    if Played>Result then Result:=Min(Played,Now.WindowMilliseconds);
  end;
end;

constructor TTimeShiftSession.Create(const Directory:string;Maximum:Int64;const Lease:IIPTVConnectionLease);
begin
  inherited Create;FInputStopped:=1;
  if Lease=nil then raise EArgumentException.Create('The source connection lease is required.');
  FStore:=TTimeShiftStore.Create(Directory,Maximum);FLease:=Lease;
end;
destructor TTimeShiftSession.Destroy;
begin Cancel;FLease:=nil;FStore:=nil;inherited;end;
procedure TTimeShiftSession.Start(const URL:string;const Options:TArray<string>;HLS:Boolean);
begin
  var UseMux:=IsIPTVMuxNetworkSource(URL);
  if not IsHTTPReference(URL) and not UseMux then
    raise EArgumentException.Create('Timeshift requires HTTP/HLS, UDP, RTP or RTSP input.');
  var UseHLS:=HLS or IsHLSDownloadURL(URL);
  var Keep:IIPTVTimeShiftSession:=Self;var Store:=FStore;var Lease:=FLease;
  var Headers:=Copy(Options); // snapshot before worker; never read form-owned arrays.
  var Worker:=TThread.CreateAnonymousThread(
    procedure
    begin
      var HTTP:THTTPClient:=nil;var Input:TTimeShiftHTTPStream:=nil;var ErrorCode:='';
      try
        try
          Store.CleanAbandoned;
          if UseMux then
          begin
            Input:=TTimeShiftHTTPStream.Create(Store);
            IngestIPTVNetworkMux(URL,Store.IngestDirectory,
              function:Boolean begin Result:=Store.Cancelled;end,
              procedure(Bytes:TBytes;Count:Integer) begin if Count>0 then Input.WriteBuffer(Bytes[0],Count);end);
          end
          else if UseHLS then
          begin
            if IPTVAdvancedHLSAvailable then
            begin
              Input:=TTimeShiftHTTPStream.Create(Store);
              IngestIPTVHLSMux(URL,Store.IngestDirectory,Headers,
                function:Boolean begin Result:=Store.Cancelled;end,
                procedure(Bytes:TBytes;Count:Integer) begin if Count>0 then Input.WriteBuffer(Bytes[0],Count);end);
            end
            else
              IngestHLSTimeShift(URL,Store.IngestDirectory,Headers,
                function:Boolean begin Result:=Store.Cancelled;end,
                procedure(Bytes:TBytes;Count:Integer) begin if Count>0 then Store.Append(Bytes[0],Count);end);
          end
          else
          begin
          HTTP:=THTTPClient.Create;Input:=TTimeShiftHTTPStream.Create(Store);
          HTTP.HandleRedirects:=False;HTTP.ConnectionTimeout:=3000;HTTP.ResponseTimeout:=3500;
          HTTP.OnReceiveData:=Input.Receive;
          for var Option in Headers do
          begin
            var Name,Value:string;
            if StartsText(':http-user-agent=',Option) then begin Name:='User-Agent';Value:=Copy(Option,18,MaxInt);end
            else if StartsText(':http-referrer=',Option) then begin Name:='Referer';Value:=Copy(Option,16,MaxInt);end
            else Continue;
            if (Length(Value)>2048) or TRegEx.IsMatch(Value,'[\x00-\x1f\x7f]') then
              raise EArgumentException.Create('Invalid timeshift header.');
            HTTP.CustomHeaders[Name]:=Value;
          end;
          var Reply:=HTTP.Get(URL,Input,[TNameValuePair.Create('Accept-Encoding','identity')]);
          if not Store.Cancelled and (Reply.StatusCode<>200) then ErrorCode:='timeshift-http-unavailable';
          end;
        except
          on E:EAbort do begin if not Store.Cancelled then ErrorCode:='timeshift-input-ended';end;
          on E:Exception do if not Store.Cancelled then
            if StartsText('timeshift-',E.Message) then ErrorCode:=E.Message else ErrorCode:='timeshift-input-failed';
        end;
      finally
        if HTTP<>nil then HTTP.OnReceiveData:=nil;
        HTTP.Free;Input.Free;
        if Store.Snapshot.ErrorCode='' then Store.Finish(ErrorCode);Lease:=nil;FLease:=nil;
        // Cancellation only requests shutdown. This flag is published after
        // every origin HTTP handle has actually closed, before dropping Self.
        InterlockedExchange(FInputStopped,1);Keep:=nil;
      end;
    end);
  InterlockedExchange(FInputStopped,0);
  try Worker.Start;except InterlockedExchange(FInputStopped,1);Worker.Free;raise;end;
end;
function TTimeShiftSession.InputStopped:Boolean;
begin Result:=InterlockedCompareExchange(FInputStopped,0,0)<>0;end;
function TTimeShiftSession.Snapshot:TTimeShiftSnapshot;
begin Result:=FStore.Snapshot;end;
function TTimeShiftSession.CreatePlayback(Instance:Plibvlc_instance_t;DelayMilliseconds:Int64):ITimeShiftPlayback;
begin Result:=TTimeShiftPlayback.Create(FStore,Instance,DelayMilliseconds);end;
function TTimeShiftSession.CreatePreviewInput(TargetTimeMS:Int64;
  const Cancel:TFunc<Boolean>):ISeekPreviewInput;
begin Result:=FStore.CreatePreviewInput(TargetTimeMS,Cancel);end;
procedure TTimeShiftSession.Cancel;
begin if FStore<>nil then FStore.Cancel;end;

function StartIPTVTimeShift(const URL,Directory:string;const Options:TArray<string>;
  const Lease:IIPTVConnectionLease;MaximumBytes:Int64;HLS:Boolean):IIPTVTimeShiftSession;
begin
  var Session:=TTimeShiftSession.Create(Directory,MaximumBytes,Lease);Result:=Session;
  try Session.Start(URL,Options,HLS);except Result:=nil;raise;end;
end;

{$IFDEF IPTV_CORE_FIXTURES}
function RunTimeShiftStoreFixture(const Directory:string):Integer;
  procedure Check(Value:Boolean;const MessageText:string);
  begin Inc(Result);if not Value then raise Exception.Create(MessageText);end;
  function Packet(const Header:string):TBytes;
  begin
    SetLength(Result,188);FillChar(Result[0],188,$FF);
    for var I:=0 to Length(Header) div 2-1 do Result[I]:=StrToInt('$'+Copy(Header,I*2+1,2));
  end;
  function PCRPacket(Ticks:Int64):TBytes;
  begin
    Result:=Packet('47010120B710');
    Result[6]:=(Ticks shr 25) and $FF;Result[7]:=(Ticks shr 17) and $FF;
    Result[8]:=(Ticks shr 9) and $FF;Result[9]:=(Ticks shr 1) and $FF;
    Result[10]:=((Ticks and 1) shl 7) or $7E;Result[11]:=0;
  end;
begin
  Result:=0;
  var Raw:=TTimeShiftStore.Create(Directory,32*Int64(1024)*1024);
  var Store:ITimeShiftStore:=Raw;var SessionDirectory:=Raw.FDirectory;
  var OtherRaw:=TTimeShiftStore.Create(Directory,32*Int64(1024)*1024);
  var Other:ITimeShiftStore:=OtherRaw;var OtherDirectory:=OtherRaw.FDirectory;
  try
    Store.CleanAbandoned;Check(TDirectory.Exists(OtherDirectory),'active session lock prevents cleanup');
    var Orphan:=TPath.Combine(Directory,'session-'+TGUID.NewGuid.ToString.Replace('{','').Replace('}',''));
    TDirectory.CreateDirectory(Orphan);TFile.WriteAllText(TPath.Combine(Orphan,'.lease'),'');
    TFile.WriteAllText(TPath.Combine(Orphan,'1.ts'),'fixture');Store.CleanAbandoned;
    Check(not TDirectory.Exists(Orphan),'abandoned numeric ring files are reclaimed on worker startup');
    var PAT:=Packet('474000100000B00D0001C100000001E100E8F95E7D');
    var PMT:=Packet('474100100002B0120001C10000E101F0001BE101F0004FC43D1B');
    Store.Append(PAT[0],188);Store.Append(PMT[0],188);
    for var I:=0 to 333 do begin var P:=PCRPacket(Int64(I)*3003);Store.Append(P[0],188);end;
    var State:=Store.Snapshot;
    Check(State.CanSeek and (State.WindowMilliseconds=11111),'PCR fractional ticks are not cumulatively rounded away');
    var Position:Int64;var Prefix:TBytes;
    Check(Store.PositionForDelay(2000,Position,Prefix) and (Length(Prefix)=376),'indexed local rewind prefixes PAT and PMT');
    var Buffer:array[0..187] of Byte;var Expired:Boolean;
    Check((Store.ReadAt(Position,@Buffer[0],188,Expired)=188) and (Buffer[0]=$47) and not Expired,
      'local reader opens a still-growing shared writer file');
    Check(not Store.CanReadPosition(High(Int64),Expired) and not Expired,'future byte seeks cannot escape retained data');
    Check((State.WindowStartMS=0) and (State.WindowEndMS=11111),'preview absolute ring timeline is explicit');
    var Preview:=Store.CreatePreviewInput(8000,nil);
    Check((Preview<>nil) and Preview.StillValid and TFile.Exists(Preview.Path),'preview snapshots existing ring bytes without a producer');
    var PreviewPath:=Preview.Path;var PreviewBytes:=TFile.ReadAllBytes(PreviewPath);
    Check((Length(PreviewBytes)>376) and (Length(PreviewBytes)<=16*1024*1024) and
      CompareMem(@PreviewBytes[0],@PAT[0],188) and CompareMem(@PreviewBytes[188],@PMT[0],188),
      'preview snapshot begins with exact retained PAT/PMT and stays within byte quota');
    Check((Preview.PositionMS>=0) and (Preview.PositionMS<=4000),'preview offset is relative to retained prefix');
    Check((Store.CreatePreviewInput(-1,nil)=nil) and
      (Store.CreatePreviewInput(State.WindowEndMS+1,nil)=nil),'preview rejects past/future times outside actual ring');
    Check(Store.CreatePreviewInput(8000,function:Boolean begin Result:=True;end)=nil,
      'cancelled preview never publishes a slice');
    var Payload:TBytes;SetLength(Payload,188*256);var NullPacket:=Packet('471FFF10');
    for var I:=0 to 255 do Move(NullPacket[0],Payload[I*188],188);
    // G128: a PCR discontinuity starts a new epoch. Older-epoch positions are
    // refused (their PAT/PMT may differ); a new-epoch snapshot never crosses it.
    var BreakOffset:=Raw.FNextOffset;var Restart:=PCRPacket(0);Store.Append(Restart[0],188);
    for var I:=1 to 333 do begin var P:=PCRPacket(Int64(I)*3003);Store.Append(P[0],188);end;
    Check(Raw.FEpoch=1,'backward PCR opens a new timeline epoch');
    Check(Store.CreatePreviewInput(8000,nil)=nil,'preview refuses a position from a previous epoch');
    var Fresh:=Store.CreatePreviewInput(Store.Snapshot.WindowEndMS-3000,nil);
    Check(Fresh<>nil,'preview inside the current epoch is produced');
    Check(StrToInt64(Fresh.Identity.Split(['|'])[1])>=BreakOffset,'current-epoch snapshot never includes bytes before the discontinuity');
    var FreshPath:=Fresh.Path;Fresh:=nil;Check(not TFile.Exists(FreshPath),'released snapshot is deleted');
    // A ring overwrite while the slice is being copied must abort the
    // extraction and leave no published or orphaned slice file.
    var Calls:=0;
    var Racing:=Store.CreatePreviewInput(Store.Snapshot.WindowEndMS-3000,
      function:Boolean
      begin
        Inc(Calls);
        if Calls=2 then for var R:=1 to 800 do Store.Append(Payload[0],Length(Payload));
        Result:=False;
      end);
    Check((Calls>=2) and (Racing=nil),'position that leaves the ring during extraction is rejected');
    Check(Length(TDirectory.GetFiles(SessionDirectory,'preview-*.ts'))=1,'aborted extraction leaves no slice file (only the live lease remains)');
    for var I:=1 to 800 do Store.Append(Payload[0],Length(Payload));
    Check(Store.Snapshot.BufferedBytes<=32*Int64(1024)*1024,'active disk quota remains bounded after rotation');
    Check((Store.ReadAt(Position,@Buffer[0],188,Expired)=-1) and Expired,'lagging reader fails explicitly after its window expires');
    Check(not Preview.StillValid and TFile.Exists(PreviewPath),'ring overwrite invalidates request but owned snapshot stays alive until decode ends');
    Preview:=nil;Check(not TFile.Exists(PreviewPath),'last preview lease deletes its owned snapshot');
    Check(Length(TDirectory.GetFiles(SessionDirectory,'*.ts'))<=9,'rotation cannot accumulate segment files');
    Store.Cancel;Check(Store.ReadAt(High(Int64),@Buffer[0],188,Expired)=-1,'cancel terminates future reads');
  finally Other:=nil;Store:=nil;end;
  Check(not TDirectory.Exists(SessionDirectory) and not TDirectory.Exists(OtherDirectory),'last store lease removes owned ring files');
end;
{$ENDIF}

end.
