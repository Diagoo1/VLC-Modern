unit IPTVHLSIngest;

interface

uses System.SysUtils, IPTVHLSDownload;

type
  THLSIngestCursor=record
    Started:Boolean;
    NextSequence,LastBaseSequence:Int64;
    TargetDurationSeconds:Integer;
    // Pure production sequence planner, exercised by the native QA fixture.
    function Prepare(const Manifest:THLSManifest;out FirstIndex:Integer;
      out ReasonCode:string):Boolean;
    procedure Commit(Sequence:Int64);
  end;

// Existing timeshift worker only. One synchronous HTTP operation at a time;
// each completed TS segment is validated in a bounded spool file, then copied
// into the same rolling disk store. Never starts a second origin player.
procedure IngestHLSTimeShift(const URL,Directory:string;const Options:TArray<string>;
  const Cancel:TFunc<Boolean>;const Append:TProc<TBytes,Integer>);

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.Math,
  System.Net.HttpClient, System.Net.URLClient, System.StrUtils,
  System.RegularExpressions, IPTVCatalogSupport;

const MaxManifestBytes=1024*1024;
  MaxSegmentBytes=64*Int64(1024)*1024;
  StorageReserve=64*Int64(1024)*1024;

type
  TIngestRequest=class
    Cancel:TFunc<Boolean>;
    Deadline:UInt64;
    procedure Check;
    procedure Receive(const Sender:TObject;ContentLength,ReadCount:Int64;var Abort:Boolean);
  end;
  TIngestManifest=class(TMemoryStream)
    Request:TIngestRequest;
    function Write(const Buffer;Count:Longint):Longint;override;
  end;
  TIngestSegment=class(TFileStream)
    Request:TIngestRequest;
    Limit:Int64;
    function Write(const Buffer;Count:Longint):Longint;override;
  end;

function THLSIngestCursor.Prepare(const Manifest:THLSManifest;out FirstIndex:Integer;
  out ReasonCode:string):Boolean;
begin
  Result:=False;FirstIndex:=0;ReasonCode:='';
  var Count:=Length(Manifest.Segments);
  if (Count=0) or (Count>4096) or (Manifest.MediaSequence<0) or
    (Manifest.MediaSequence>High(Int64)-Count) or (Manifest.VariantURL<>'') or
    Manifest.FragmentedMP4 or (Length(Manifest.Ranges)<>Count) or
    (Length(Manifest.DurationsMS)<>Count) or
    (Manifest.TargetDurationSeconds<1) or (Manifest.TargetDurationSeconds>3600) then
  begin ReasonCode:='timeshift-hls-invalid-media-playlist';Exit;end;
  if not Started then
  begin
    if not Manifest.HasEndList then
    begin
      // Begin at least three target durations behind the live edge when the
      // available window permits it (RFC 8216 section 6.3.3).
      var Duration:Int64:=0;FirstIndex:=Count;
      while (FirstIndex>0) and (Duration<3*Int64(Manifest.TargetDurationSeconds)*1000) do
      begin Dec(FirstIndex);Inc(Duration,Manifest.DurationsMS[FirstIndex]);end;
    end;
    NextSequence:=Manifest.MediaSequence+FirstIndex;
    LastBaseSequence:=Manifest.MediaSequence;
    TargetDurationSeconds:=Manifest.TargetDurationSeconds;Started:=True;
  end
  else
  begin
    if Manifest.TargetDurationSeconds<>TargetDurationSeconds then
    begin ReasonCode:='timeshift-hls-target-changed';Exit;end;
    if Manifest.MediaSequence<LastBaseSequence then
    begin ReasonCode:='timeshift-hls-sequence-rewound';Exit;end;
    if NextSequence<Manifest.MediaSequence then
    begin ReasonCode:='timeshift-hls-live-window-lost';Exit;end;
    if NextSequence>Manifest.MediaSequence+Count then
    begin ReasonCode:='timeshift-hls-sequence-mismatch';Exit;end;
    LastBaseSequence:=Manifest.MediaSequence;
    FirstIndex:=Integer(NextSequence-Manifest.MediaSequence);
  end;
  Result:=True;
end;

procedure THLSIngestCursor.Commit(Sequence:Int64);
begin
  if not Started or (Sequence<>NextSequence) or (Sequence=High(Int64)) then
    raise EStreamError.Create('timeshift-hls-invalid-segment-commit');
  Inc(NextSequence);
end;

procedure TIngestRequest.Check;
begin
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('timeshift-cancelled');
  if GetTickCount64>=Deadline then raise EStreamError.Create('timeshift-hls-request-timeout');
end;
procedure TIngestRequest.Receive(const Sender:TObject;ContentLength,ReadCount:Int64;var Abort:Boolean);
begin Abort:=(Assigned(Cancel) and Cancel()) or (GetTickCount64>=Deadline);end;

function TIngestManifest.Write(const Buffer;Count:Longint):Longint;
begin
  Request.Check;
  if (Count<0) or (Position+Count>MaxManifestBytes) then
    raise EStreamError.Create('timeshift-hls-manifest-limit');
  Result:=inherited Write(Buffer,Count);
end;
function TIngestSegment.Write(const Buffer;Count:Longint):Longint;
begin
  Request.Check;
  if (Count<0) or (Position+Count>Limit) then
    raise EStreamError.Create('timeshift-hls-segment-limit');
  Result:=inherited Write(Buffer,Count);
end;

procedure IngestHLSTimeShift(const URL,Directory:string;const Options:TArray<string>;
  const Cancel:TFunc<Boolean>;const Append:TProc<TBytes,Integer>);
var HTTP:THTTPClient;Request:TIngestRequest;Spool,MediaURL:string;
  procedure Check;
  begin if Assigned(Cancel) and Cancel() then raise EAbort.Create('timeshift-cancelled');end;
  function Resource(const Address:string;Destination:TStream;const Headers:TNetHeaders):IHTTPResponse;
  begin
    Check;
    if IsSameHTTPOrigin(URL,Address) then Exit(HTTP.Get(Address,Destination,Headers));
    // Origin headers/cookies never accompany a CDN request. A fresh isolated
    // client cannot carry credentials back from a preceding CDN response.
    var Isolated:=THTTPClient.Create;
    try
      Isolated.HandleRedirects:=False;Isolated.ConnectionTimeout:=3000;
      Isolated.ResponseTimeout:=3500;Isolated.OnReceiveData:=Request.Receive;
      Result:=Isolated.Get(Address,Destination,Headers);
    finally Isolated.OnReceiveData:=nil;Isolated.Free;end;
  end;
  procedure ValidateResponse(const Reply:IHTTPResponse;Size:Int64;ExpectedStatus:Integer);
  begin
    Request.Check;
    if (Reply.StatusCode=401) or (Reply.StatusCode=403) then
      raise EStreamError.Create('timeshift-hls-auth-expired');
    if (Reply.StatusCode>=300) and (Reply.StatusCode<400) then
      raise EStreamError.Create('timeshift-hls-redirect-unsupported');
    if (Reply.StatusCode<>ExpectedStatus) or (Size<=0) or
      ((Reply.ContentLength>=0) and (Reply.ContentLength<>Size)) then
      raise EStreamError.Create('timeshift-hls-http-unavailable');
    if (Reply.HeaderValue['Content-Encoding']<>'') and
      not SameText(Reply.HeaderValue['Content-Encoding'],'identity') then
      raise EStreamError.Create('timeshift-hls-content-encoding-unsupported');
  end;
  function Manifest(const Address:string):THLSManifest;
  begin
    Request.Deadline:=GetTickCount64+12000;
    var Data:=TIngestManifest.Create;
    try
      Data.Request:=Request;
      var Reply:=Resource(Address,Data,[TNameValuePair.Create('Accept-Encoding','identity')]);
      ValidateResponse(Reply,Data.Size,200);
      var Bytes:TBytes;SetLength(Bytes,Data.Size);Data.Position:=0;Data.ReadBuffer(Bytes[0],Length(Bytes));
      var Encoding:=TUTF8Encoding.Create(False);var Text:string;
      try Text:=Encoding.GetString(Bytes);finally Encoding.Free;end;
      var Reason:string;
      if not ParseHLSTimeShiftPlaylist(Text,Address,Result,Reason) then
        if StartsText('timeshift-',Reason) then raise EStreamError.Create(Reason)
        else raise EStreamError.Create('timeshift-'+Reason);
    finally Data.Free;end;
  end;
  procedure Segment(const Address:string;const Range:THLSByteRange);
  begin
    Check;
    var FreeBytes,VolumeBytes:Int64;
    if not GetDiskFreeSpaceEx(PChar(Directory),FreeBytes,VolumeBytes,nil) or
      (FreeBytes<StorageReserve+188*3) then raise EStreamError.Create('timeshift-disk-low');
    Request.Deadline:=GetTickCount64+60000;
    var Output:=TIngestSegment.Create(Spool,fmCreate);
    try
      Output.Request:=Request;Output.Limit:=Min(MaxSegmentBytes,FreeBytes-StorageReserve);
      var Headers:TNetHeaders:=[TNameValuePair.Create('Accept-Encoding','identity')];
      var Status:=200;
      if Range.Count>0 then
      begin
        Output.Limit:=Min(Output.Limit,Range.Count);Status:=206;
        Headers:=Headers+[TNameValuePair.Create('Range','bytes='+IntToStr(Range.Offset)+'-'+
          IntToStr(Range.Offset+Range.Count-1))];
      end;
      var Reply:=Resource(Address,Output,Headers);
      ValidateResponse(Reply,Output.Size,Status);
      if Range.Count>0 then
      begin
        var Match:=TRegEx.Match(Reply.HeaderValue['Content-Range'],'\Abytes ([0-9]+)-([0-9]+)/([0-9]+|\*)\z');
        if not Match.Success or (Output.Size<>Range.Count) or
          (StrToInt64Def(Match.Groups[1].Value,-1)<>Range.Offset) or
          (StrToInt64Def(Match.Groups[2].Value,-1)<>Range.Offset+Range.Count-1) or
          ((Match.Groups[3].Value<>'*') and
            (StrToInt64Def(Match.Groups[3].Value,-1)<Range.Offset+Range.Count)) then
          raise EStreamError.Create('timeshift-hls-range-mismatch');
      end;
    finally Output.Free;end;
    var Input:=TFileStream.Create(Spool,fmOpenRead or fmShareDenyWrite);
    try
      if (Input.Size<188*3) or (Input.Size mod 188<>0) then
        raise EStreamError.Create('timeshift-hls-source-is-not-ts');
      var Buffer:TBytes;SetLength(Buffer,188*256);
      // Validate the complete HTTP body before committing any of this segment
      // to the replay window. An HTTP error page/truncated TS cannot be played.
      while Input.Position<Input.Size do
      begin
        Check;var Count:=Integer(Min(Int64(Length(Buffer)),Input.Size-Input.Position));
        Input.ReadBuffer(Buffer[0],Count);
        for var I:=0 to Count div 188-1 do
          if (Buffer[I*188]<>$47) or ((Buffer[I*188+1] and $80)<>0) or
            ((Buffer[I*188+3] and $C0)<>0) then
            raise EStreamError.Create('timeshift-hls-invalid-ts');
      end;
      Input.Position:=0;
      while Input.Position<Input.Size do
      begin
        Check;var Count:=Integer(Min(Int64(Length(Buffer)),Input.Size-Input.Position));
        Input.ReadBuffer(Buffer[0],Count);Append(Buffer,Count);
      end;
    finally Input.Free;end;
    TFile.Delete(Spool);
  end;
begin
  if not IsHTTPReference(URL) or not TPath.IsPathRooted(Directory) or not Assigned(Append) then
    raise EArgumentException.Create('timeshift-hls-invalid-input');
  HTTP:=THTTPClient.Create;Request:=TIngestRequest.Create;
  Spool:=TPath.Combine(Directory,'incoming.ts');MediaURL:=URL;
  try
    Request.Cancel:=Cancel;
    HTTP.HandleRedirects:=False;HTTP.ConnectionTimeout:=3000;HTTP.ResponseTimeout:=3500;
    HTTP.OnReceiveData:=Request.Receive;
    for var Option in Options do
    begin
      var Name,Value:string;
      if StartsText(':http-user-agent=',Option) then begin Name:='User-Agent';Value:=Copy(Option,18,MaxInt);end
      else if StartsText(':http-referrer=',Option) then begin Name:='Referer';Value:=Copy(Option,16,MaxInt);end
      else Continue;
      if (Length(Value)>2048) or TRegEx.IsMatch(Value,'[\x00-\x1f\x7f]') then
        raise EArgumentException.Create('timeshift-invalid-header');
      HTTP.CustomHeaders[Name]:=Value;
    end;
    var Current:=Manifest(MediaURL);
    if Current.VariantURL<>'' then
    begin
      MediaURL:=Current.VariantURL;Current:=Manifest(MediaURL);
      if Current.VariantURL<>'' then raise EStreamError.Create('timeshift-hls-nested-master-unsupported');
    end;
    var Cursor:=Default(THLSIngestCursor);var ProgressAt:=GetTickCount64;
    var LastFetchAt:=GetTickCount64;var PreviousFingerprint:='';
    repeat
      Check;
      var First:Integer;var Reason:string;
      if not Cursor.Prepare(Current,First,Reason) then raise EStreamError.Create(Reason);
      for var I:=First to High(Current.Segments) do
      begin
        Segment(Current.Segments[I],Current.Ranges[I]);
        Cursor.Commit(Current.MediaSequence+I);ProgressAt:=GetTickCount64;
      end;
      if Current.HasEndList then Exit;
      var StaleMS:=Max(UInt64(30000),Min(UInt64(120000),UInt64(Current.TargetDurationSeconds)*3000));
      if GetTickCount64-ProgressAt>StaleMS then raise EStreamError.Create('timeshift-hls-playlist-stalled');
      var ReloadMS:=UInt64(Current.TargetDurationSeconds)*1000;
      if Current.Fingerprint=PreviousFingerprint then ReloadMS:=Max(UInt64(500),ReloadMS div 2);
      PreviousFingerprint:=Current.Fingerprint;
      while GetTickCount64-LastFetchAt<ReloadMS do
      begin Check;Sleep(50);end;
      LastFetchAt:=GetTickCount64;Current:=Manifest(MediaURL);
    until False;
  finally
    HTTP.OnReceiveData:=nil;HTTP.Free;Request.Free;
    if TFile.Exists(Spool) then try TFile.Delete(Spool);except end;
  end;
end;

end.
