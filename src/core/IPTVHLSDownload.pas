unit IPTVHLSDownload;

interface

uses System.SysUtils, System.Net.HttpClient;

type
  THLSResult = (hrComplete, hrPaused, hrUnavailable, hrInvalid, hrUnsupported);
  THLSByteRange = record
    Offset, Count:Int64; // Count=-1: complete resource.
  end;
  THLSManifest = record
    VariantURL, Fingerprint, InitURL: string;
    Segments: TArray<string>;
    Ranges:TArray<THLSByteRange>;
    FragmentedMP4:Boolean;
    // Used by the rolling TS ingest adapter; offline output still requires
    // ENDLIST. Sequence IDs are not inferred from filenames or query strings.
    MediaSequence:Int64;
    TargetDurationSeconds:Integer;
    HasEndList:Boolean;
    DurationsMS:TArray<Int64>;
  end;
  THLSProgress = reference to procedure(BytesDone,TotalBytes:Int64);
  THLSDetails = reference to procedure(const Code:string;SegmentsDone,TotalSegments:Integer);

function IsHLSDownloadURL(const URL:string):Boolean;
function HLSOfflineCapabilities:string;
// Pure bounded parser, also exercised by the Windows parser fixture.
function ParseHLSPlaylist(const Text,BaseURL:string;out Manifest:THLSManifest;
  out ReasonCode:string):Boolean;
function ParseHLSTimeShiftPlaylist(const Text,BaseURL:string;out Manifest:THLSManifest;
  out ReasonCode:string):Boolean;
// Called on the existing offline worker with its HTTP client, account lease,
// process transfer mutex and rate limiter already held/configured.
function DownloadHLSVOD(HTTP:THTTPClient;const URL,Target,ExpectedSHA256:string;
  const Resolve:TFunc<string>;const Pause:TFunc<Boolean>;const Throttle:TProc<Integer>;
  const Progress:THLSProgress;const Details:THLSDetails;out ReasonCode:string):THLSResult;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.Hash, System.JSON,
  System.Math, System.StrUtils, System.RegularExpressions, System.Generics.Collections,
  System.Net.URLClient, IPTVCatalogSupport, PlaylistSource;

const MaxManifestBytes=1024*1024; MaxSegments=4096; MaxVariants=64;
      MaxSegmentBytes:Int64=64*Int64(1024)*1024;
      MaxOutputBytes:Int64=16*Int64(1024)*1024*1024;
      StorageReserve:Int64=32*Int64(1024)*1024;

type
  EHLSUnsupported=class(Exception);
  EHLSInvalid=class(Exception);
  EHLSUnavailable=class(Exception);
  EHLSAuth=class(Exception);
  TManifestStream=class(TMemoryStream)
    Pause:TFunc<Boolean>;
    Throttle:TProc<Integer>;
    Exceeded:Boolean;
    function Write(const Buffer;Count:Longint):Longint;override;
  end;
  TSegmentStream=class(TFileStream)
    Pause:TFunc<Boolean>;
    Throttle:TProc<Integer>;
    Progress:THLSProgress;
    Committed,Limit:Int64;
    Exceeded:Boolean;
    function Write(const Buffer;Count:Longint):Longint;override;
  end;
  TSegmentCheckpoint=record
    Bytes:Int64;
    SHA256:string;
  end;

procedure CheckPause(const Pause:TFunc<Boolean>);
begin if Assigned(Pause) and Pause() then raise EAbort.Create('hls-paused');end;

function TManifestStream.Write(const Buffer;Count:Longint):Longint;
begin
  CheckPause(Pause);
  if (Count<0) or (Position+Count>MaxManifestBytes) then
  begin Exceeded:=True;raise EHLSUnsupported.Create('hls-manifest-limit');end;
  if Assigned(Throttle) then Throttle(Count);
  Result:=inherited Write(Buffer,Count);
end;

function TSegmentStream.Write(const Buffer;Count:Longint):Longint;
begin
  CheckPause(Pause);
  if (Count<0) or (Position+Count>Limit) then
  begin Exceeded:=True;raise EHLSUnavailable.Create('hls-segment-or-storage-limit');end;
  if Assigned(Throttle) then Throttle(Count);
  Result:=inherited Write(Buffer,Count);
  if Assigned(Progress) then Progress(Committed+Position,-1);
end;

function IsHLSDownloadURL(const URL:string):Boolean;
begin Result:=TRegEx.IsMatch(URL,'\.m3u8(?:[?#]|$)',[roIgnoreCase]);end;

function HLSOfflineCapabilities:string;
begin
  Result:='Finite ENDLIST, unencrypted single-program MPEG-TS or fMP4 with one stable initialization map; '+
    'explicit/implicit byte ranges, isolated CDN requests without HTTPS downgrade, one master level, '+
    'at most 4096 segments. Output TS for MPEG-TS or MP4 for fMP4. Encryption/DRM, live, '+
    'external audio/video renditions, changing maps and discontinuities require another adapter.';
end;

function HLSReference(const Base,Value:string):string;
begin
  Result:=ResolveCatalogReference(Base,Value);
  if (Length(Result)>4096) or not IsHTTPReference(Result) or (Pos('#',Result)>0) or
    (StartsText('https://',Base) and not StartsText('https://',Result)) then
    raise EHLSUnsupported.Create('hls-invalid-or-downgrade-reference');
end;

function HLSRange(const Text:string; PreviousOffset,PreviousCount:Int64):THLSByteRange;
begin
  Result:=Default(THLSByteRange);Result.Count:=-1;
  if Text='' then Exit;
  if not TRegEx.IsMatch(Text,'\A[0-9]{1,12}(?:@[0-9]{1,16})?\z') then
    raise EHLSInvalid.Create('hls-invalid-byte-range');
  var At:=Pos('@',Text);var CountText:=Text;
  if At>0 then CountText:=Copy(Text,1,At-1);
  Result.Count:=StrToInt64Def(CountText,-1);
  if (Result.Count<1) or (Result.Count>MaxSegmentBytes) then
    raise EHLSUnsupported.Create('hls-byte-range-limit');
  if At>0 then Result.Offset:=StrToInt64Def(Copy(Text,At+1,MaxInt),-1)
  else
  begin
    if (PreviousOffset<0) or (PreviousCount<=0) then raise EHLSInvalid.Create('hls-implicit-range-without-predecessor');
    Result.Offset:=PreviousOffset+PreviousCount;
  end;
  if (Result.Offset<0) or (Result.Offset>High(Int64)-Result.Count) then
    raise EHLSInvalid.Create('hls-invalid-byte-range');
end;

function ReadAttributes(const Text:string):TDictionary<string,string>;
begin
  Result:=TDictionary<string,string>.Create;
  try
    var I:=1;
    while I<=Length(Text) do
    begin
      var Start:=I;
      while (I<=Length(Text)) and (Text[I]<>'=') do Inc(I);
      if I>Length(Text) then raise EHLSInvalid.Create('hls-invalid-attributes');
      var Key:=Copy(Text,Start,I-Start);
      if not TRegEx.IsMatch(Key,'\A[A-Z0-9-]{1,64}\z') or Result.ContainsKey(Key) then
        raise EHLSInvalid.Create('hls-invalid-attributes');
      Inc(I);
      if I>Length(Text) then raise EHLSInvalid.Create('hls-invalid-attributes');
      var Value:string;
      if Text[I]='"' then
      begin
        Inc(I);Start:=I;
        while (I<=Length(Text)) and (Text[I]<>'"') do Inc(I);
        if I>Length(Text) then raise EHLSInvalid.Create('hls-invalid-attributes');
        Value:=Copy(Text,Start,I-Start);Inc(I);
      end
      else
      begin
        Start:=I;while (I<=Length(Text)) and (Text[I]<>',') do Inc(I);
        Value:=Copy(Text,Start,I-Start);
      end;
      if Value='' then raise EHLSInvalid.Create('hls-invalid-attributes');
      Result.Add(Key,Value);
      if I<=Length(Text) then
      begin
        if Text[I]<>',' then raise EHLSInvalid.Create('hls-invalid-attributes');
        Inc(I);if I>Length(Text) then raise EHLSInvalid.Create('hls-invalid-attributes');
      end;
    end;
  except Result.Free;raise;end;
end;

function ParseHLSPlaylistMode(const Text,BaseURL:string;AllowLive:Boolean;out Manifest:THLSManifest;
  out ReasonCode:string):Boolean;
begin
  Result:=False;Manifest:=Default(THLSManifest);ReasonCode:='';
  try
    if (Length(Text)>MaxManifestBytes) or not IsHTTPReference(BaseURL) then
      raise EHLSInvalid.Create('hls-invalid-manifest');
    if TRegEx.IsMatch(Text,'[\x00-\x08\x0b\x0c\x0e-\x1f]') then
      raise EHLSInvalid.Create('hls-invalid-manifest');
    var Lines:=TStringList.Create;
    try
      Lines.Text:=Text;
      if (Lines.Count=0) or (Trim(Lines[0])<>'#EXTM3U') or (Lines.Count>20000) then
        raise EHLSInvalid.Create('hls-invalid-manifest');
      var Pending:=0;var Variants:=0;var Bandwidth:Int64:=0;var BestBandwidth:Int64:=High(Int64);
      var DurationText:='';var MediaSequence:string:='0';var TargetDuration:=0;
      var RangeText:='';var InitRange:=Default(THLSByteRange);InitRange.Count:=-1;
      var SawEnd:=False;var SawTarget:=False;var SawSequence:=False;var SawType:=False;
      var Durations:TArray<string>:=nil;
      var Format:=TFormatSettings.Create;Format.DecimalSeparator:='.';Format.ThousandSeparator:=#0;
      for var I:=1 to Lines.Count-1 do
      begin
        var Line:=Trim(Lines[I]);
        if Line='' then Continue;
        if Length(Line)>16384 then raise EHLSUnsupported.Create('hls-line-limit');
        if Line[1]<>'#' then
        begin
          if Pending=1 then
          begin
            Inc(Variants);if Variants>MaxVariants then raise EHLSUnsupported.Create('hls-variant-limit');
            var Address:=HLSReference(BaseURL,Line);
            if Bandwidth<BestBandwidth then begin BestBandwidth:=Bandwidth;Manifest.VariantURL:=Address;end;
          end
          else if Pending=2 then
          begin
            if Length(Manifest.Segments)>=MaxSegments then raise EHLSUnsupported.Create('hls-segment-limit');
            var Address:=HLSReference(BaseURL,Line);
            var PreviousOffset:Int64:=-1;var PreviousCount:Int64:=-1;
            var Last:=High(Manifest.Segments);
            if (Last>=0) and (Manifest.Segments[Last]=Address) then
            begin PreviousOffset:=Manifest.Ranges[Last].Offset;PreviousCount:=Manifest.Ranges[Last].Count;end;
            var Range:=HLSRange(RangeText,PreviousOffset,PreviousCount);RangeText:='';
            Manifest.Segments:=Manifest.Segments+[Address];Manifest.Ranges:=Manifest.Ranges+[Range];
            Durations:=Durations+[DurationText];
            Manifest.DurationsMS:=Manifest.DurationsMS+[Round(StrToFloat(DurationText,Format)*1000)];
          end
          else raise EHLSInvalid.Create('hls-uri-without-tag');
          Pending:=0;Continue;
        end;
        if StartsStr('#EXT-X-STREAM-INF:',Line) then
        begin
          if (Pending<>0) or (Length(Manifest.Segments)>0) or (Manifest.InitURL<>'') then
            raise EHLSInvalid.Create('hls-mixed-manifest');
          var Attributes:=ReadAttributes(Copy(Line,Length('#EXT-X-STREAM-INF:')+1,MaxInt));
          try
            if Attributes.ContainsKey('AUDIO') or Attributes.ContainsKey('VIDEO') or
              Attributes.ContainsKey('SUBTITLES') or Attributes.ContainsKey('HDCP-LEVEL') or
              (Attributes.ContainsKey('CLOSED-CAPTIONS') and (Attributes['CLOSED-CAPTIONS']<>'NONE')) then
              raise EHLSUnsupported.Create('hls-external-renditions-or-protection');
            var Value:string;
            if not Attributes.TryGetValue('BANDWIDTH',Value) or not TryStrToInt64(Value,Bandwidth) or
              (Bandwidth<=0) or (Bandwidth>10000000000) then raise EHLSInvalid.Create('hls-invalid-bandwidth');
          finally Attributes.Free;end;
          Pending:=1;
        end
        else if StartsStr('#EXTINF:',Line) then
        begin
          if (Pending<>0) or (Variants>0) then raise EHLSInvalid.Create('hls-mixed-manifest');
          var Value:=Copy(Line,Length('#EXTINF:')+1,MaxInt);var Comma:=Pos(',',Value);
          if Comma<2 then raise EHLSInvalid.Create('hls-invalid-duration');
          DurationText:=Copy(Value,1,Comma-1);
          var Duration:Double;
          if not TRegEx.IsMatch(DurationText,'\A[0-9]{1,5}(\.[0-9]{1,6})?\z') or
            not TryStrToFloat(DurationText,Duration,Format) or (Duration<=0) or (Duration>3600) then
            raise EHLSInvalid.Create('hls-invalid-duration');
          Pending:=2;
        end
        else if StartsStr('#EXT-X-BYTERANGE:',Line) then
        begin
          if (Variants>0) or (RangeText<>'') then raise EHLSInvalid.Create('hls-duplicate-byte-range');
          RangeText:=Copy(Line,Length('#EXT-X-BYTERANGE:')+1,MaxInt);
        end
        else if StartsStr('#EXT-X-MAP:',Line) then
        begin
          if (Variants>0) or (Manifest.InitURL<>'') or (Length(Manifest.Segments)>0) then
            raise EHLSUnsupported.Create('hls-changing-initialization-map');
          var Attributes:=ReadAttributes(Copy(Line,Length('#EXT-X-MAP:')+1,MaxInt));
          try
            var Address:string;
            if not Attributes.TryGetValue('URI',Address) then raise EHLSInvalid.Create('hls-map-uri-missing');
            Manifest.InitURL:=HLSReference(BaseURL,Address);Manifest.FragmentedMP4:=True;
            var Range:string;
            if Attributes.TryGetValue('BYTERANGE',Range) then InitRange:=HLSRange(Range,-1,-1);
          finally Attributes.Free;end;
        end
        else if Line='#EXT-X-DISCONTINUITY' then raise EHLSUnsupported.Create('hls-discontinuity-requires-remux')
        else if Line='#EXT-X-ENDLIST' then
        begin if SawEnd then raise EHLSInvalid.Create('hls-duplicate-endlist');SawEnd:=True;end
        else if StartsStr('#EXT-X-TARGETDURATION:',Line) then
        begin
          if SawTarget then raise EHLSInvalid.Create('hls-duplicate-target');SawTarget:=True;
          TargetDuration:=StrToIntDef(Copy(Line,Length('#EXT-X-TARGETDURATION:')+1,MaxInt),0);
          if (TargetDuration<1) or (TargetDuration>3600) then raise EHLSInvalid.Create('hls-invalid-target');
        end
        else if StartsStr('#EXT-X-MEDIA-SEQUENCE:',Line) then
        begin
          if SawSequence or (Length(Manifest.Segments)>0) then raise EHLSInvalid.Create('hls-invalid-sequence');
          SawSequence:=True;MediaSequence:=Copy(Line,Length('#EXT-X-MEDIA-SEQUENCE:')+1,MaxInt);
          var Sequence:Int64;
          if not TryStrToInt64(MediaSequence,Sequence) or (Sequence<0) then raise EHLSInvalid.Create('hls-invalid-sequence');
        end
        else if StartsStr('#EXT-X-PLAYLIST-TYPE:',Line) then
        begin
          if SawType then raise EHLSInvalid.Create('hls-duplicate-type');SawType:=True;
          if (Line<>'#EXT-X-PLAYLIST-TYPE:VOD') and (Line<>'#EXT-X-PLAYLIST-TYPE:EVENT') then
            raise EHLSUnsupported.Create('hls-playlist-type');
        end
        else if StartsStr('#EXT-X-KEY:',Line) then
        begin if Line<>'#EXT-X-KEY:METHOD=NONE' then raise EHLSUnsupported.Create('hls-encryption-unsupported');end
        else if StartsStr('#EXT-X-VERSION:',Line) then
        begin
          var Version:=StrToIntDef(Copy(Line,Length('#EXT-X-VERSION:')+1,MaxInt),0);
          if (Version<1) or (Version>7) then raise EHLSUnsupported.Create('hls-version-unsupported');
        end
        else if (Line='#EXT-X-INDEPENDENT-SEGMENTS') or
          StartsStr('#EXT-X-PROGRAM-DATE-TIME:',Line) or
          (Line='#EXT-X-ALLOW-CACHE:YES') or (Line='#EXT-X-ALLOW-CACHE:NO') then Continue
        else if StartsStr('#EXT',Line) then raise EHLSUnsupported.Create('hls-tag-unsupported');
      end;
      if (Pending<>0) or (RangeText<>'') then raise EHLSInvalid.Create('hls-missing-uri');
      if Variants>0 then
      begin
        if SawEnd or SawTarget or SawSequence or SawType or (Manifest.InitURL<>'') then
          raise EHLSInvalid.Create('hls-mixed-manifest');
        Exit(True);
      end;
      if not SawEnd and not AllowLive then raise EHLSUnsupported.Create('hls-live-playlist');
      if (Length(Manifest.Segments)=0) or not SawTarget then raise EHLSInvalid.Create('hls-empty-manifest');
      Manifest.MediaSequence:=StrToInt64(MediaSequence);
      if Manifest.MediaSequence>High(Int64)-Length(Manifest.Segments) then
        raise EHLSInvalid.Create('hls-sequence-overflow');
      Manifest.TargetDurationSeconds:=TargetDuration;Manifest.HasEndList:=SawEnd;
      if AllowLive and Manifest.FragmentedMP4 then
        raise EHLSUnsupported.Create('timeshift-hls-map-requires-remux');
      var Hash:=THashSHA2.Create;
      var Data:=TEncoding.UTF8.GetBytes('hls-media-v2'+#0+MediaSequence+#0+IntToStr(TargetDuration)+#0+Manifest.InitURL+#0+
        IntToStr(InitRange.Offset)+':'+IntToStr(InitRange.Count)+#10);
      Hash.Update(Data,Length(Data));
      for var I:=0 to High(Manifest.Segments) do
      begin
        if Round(StrToFloat(Durations[I],Format))>TargetDuration then raise EHLSInvalid.Create('hls-duration-exceeds-target');
        Data:=TEncoding.UTF8.GetBytes(Manifest.Segments[I]+#0+Durations[I]+#0+
          IntToStr(Manifest.Ranges[I].Offset)+':'+IntToStr(Manifest.Ranges[I].Count)+#10);
        Hash.Update(Data,Length(Data));
      end;
      Manifest.Fingerprint:=Hash.HashAsString;
      if Manifest.FragmentedMP4 then
      begin Manifest.Segments:=[Manifest.InitURL]+Manifest.Segments;Manifest.Ranges:=[InitRange]+Manifest.Ranges;end;
      Result:=True;
    finally Lines.Free;end;
  except
    on E:EHLSUnsupported do ReasonCode:=E.Message;
    on E:EHLSInvalid do ReasonCode:=E.Message;
    on E:Exception do ReasonCode:='hls-invalid-manifest';
  end;
end;

function ParseHLSPlaylist(const Text,BaseURL:string;out Manifest:THLSManifest;
  out ReasonCode:string):Boolean;
begin Result:=ParseHLSPlaylistMode(Text,BaseURL,False,Manifest,ReasonCode);end;

function ParseHLSTimeShiftPlaylist(const Text,BaseURL:string;out Manifest:THLSManifest;
  out ReasonCode:string):Boolean;
begin Result:=ParseHLSPlaylistMode(Text,BaseURL,True,Manifest,ReasonCode);end;

function HashRange(Input:TStream;Count:Int64;const Pause:TFunc<Boolean>):string;
begin
  var Hash:=THashSHA2.Create;var Buffer:TBytes;SetLength(Buffer,64*1024);
  while Count>0 do
  begin
    CheckPause(Pause);
    var Size:=Integer(Min(Count,Int64(Length(Buffer))));
    if Input.Read(Buffer[0],Size)<>Size then raise EHLSInvalid.Create('hls-partial-truncated');
    Hash.Update(Buffer,Size);Dec(Count,Size);
  end;
  Result:=Hash.HashAsString;
end;

procedure ValidateTS(const Path:string;const Pause:TFunc<Boolean>);
begin
  var Input:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    if (Input.Size<188*2) or (Input.Size mod 188<>0) then raise EHLSUnsupported.Create('hls-not-mpeg-ts');
    var First:Byte;Input.ReadBuffer(First,1);Input.Position:=0;
    if First<>$47 then raise EHLSUnsupported.Create('hls-not-mpeg-ts');
    var Buffer:TBytes;SetLength(Buffer,188*256);
    var ProgramNumber:Integer:=-1;var PMTPID:Integer:=-1;var SawPMT:=False;
    while Input.Position<Input.Size do
    begin
      CheckPause(Pause);
      var Count:=Input.Read(Buffer[0],Length(Buffer));
      if (Count<=0) or (Count mod 188<>0) then raise EHLSInvalid.Create('hls-ts-truncated');
      for var Packet:=0 to Count div 188-1 do
      begin
        var Offset:=Packet*188;var Stop:=Offset+188;
        if (Buffer[Offset]<>$47) or ((Buffer[Offset+1] and $80)<>0) or
          ((Buffer[Offset+3] and $30)=0) then raise EHLSInvalid.Create('hls-ts-packet-invalid');
        if (Buffer[Offset+3] and $C0)<>0 then raise EHLSUnsupported.Create('hls-ts-scrambled');
        var PID:=((Buffer[Offset+1] and $1F) shl 8) or Buffer[Offset+2];
        if ((Buffer[Offset+3] and $10)=0) or ((Buffer[Offset+1] and $40)=0) then Continue;
        var P:=Offset+4;
        if (Buffer[Offset+3] and $20)<>0 then P:=P+1+Buffer[P];
        if P>=Stop then Continue;
        P:=P+1+Buffer[P];
        if P+8>Stop then Continue;
        if (PID=0) and (Buffer[P]=0) then
        begin
          var SectionSize:=3+((Buffer[P+1] and $0F) shl 8)+Buffer[P+2];
          if (SectionSize<16) or (P+SectionSize>Stop) or (Buffer[P+6]<>0) or (Buffer[P+7]<>0) then
            raise EHLSUnsupported.Create('hls-ts-program-table-unsupported');
          var Programs:=0;var Entry:=P+8;
          while Entry+4<=P+SectionSize-4 do
          begin
            var Number:=(Buffer[Entry] shl 8) or Buffer[Entry+1];
            if Number<>0 then
            begin
              Inc(Programs);var MapPID:=((Buffer[Entry+2] and $1F) shl 8) or Buffer[Entry+3];
              if (ProgramNumber>=0) and ((ProgramNumber<>Number) or (PMTPID<>MapPID)) then
                raise EHLSUnsupported.Create('hls-ts-program-changed');
              ProgramNumber:=Number;PMTPID:=MapPID;
            end;
            Inc(Entry,4);
          end;
          if Programs<>1 then raise EHLSUnsupported.Create('hls-ts-multiple-programs');
        end
        else if (PID=PMTPID) and (Buffer[P]=2) and
          (((Buffer[P+3] shl 8) or Buffer[P+4])=ProgramNumber) then SawPMT:=True;
      end;
    end;
    if (ProgramNumber<0) or not SawPMT then raise EHLSUnsupported.Create('hls-ts-program-tables-missing');
  finally Input.Free;end;
end;

procedure ValidateMP4Fragment(const Path:string; IsInitialization:Boolean; const Pause:TFunc<Boolean>);
var Input:TFileStream;Header:array[0..15] of Byte;SawFtyp,SawMoov,SawMoof,SawMdat:Boolean;
    Size,Position,HeaderSize:Int64;Kind:AnsiString;
begin
  Input:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    SawFtyp:=False;SawMoov:=False;SawMoof:=False;SawMdat:=False;Position:=0;
    while Position<Input.Size do
    begin
      CheckPause(Pause);
      if Input.Size-Position<8 then raise EHLSInvalid.Create('hls-mp4-truncated-box');
      Input.Position:=Position;Input.ReadBuffer(Header[0],8);HeaderSize:=8;
      Size:=(Int64(Header[0]) shl 24) or (Int64(Header[1]) shl 16) or (Int64(Header[2]) shl 8) or Header[3];
      if Size=1 then
      begin
        if Input.Size-Position<16 then raise EHLSInvalid.Create('hls-mp4-truncated-box');
        Input.ReadBuffer(Header[8],8);HeaderSize:=16;Size:=0;
        if (Header[8] and $80)<>0 then raise EHLSInvalid.Create('hls-mp4-box-limit');
        for var I:=8 to 15 do Size:=(Size shl 8) or Header[I];
      end;
      if Size=0 then Size:=Input.Size-Position;
      if (Size<HeaderSize) or (Size>Input.Size-Position) then raise EHLSInvalid.Create('hls-mp4-invalid-box');
      SetString(Kind,PAnsiChar(@Header[4]),4);
      if IsInitialization then
      begin
        if (Position=0) and (Kind<>'ftyp') then raise EHLSUnsupported.Create('hls-mp4-initialization-required');
        if Kind='ftyp' then SawFtyp:=True else if Kind='moov' then SawMoov:=True
        else if (Kind='moof') or (Kind='mdat') then raise EHLSUnsupported.Create('hls-mp4-mixed-initialization');
      end
      else
      begin
        if (Kind='ftyp') or (Kind='moov') then raise EHLSUnsupported.Create('hls-mp4-map-changed');
        if Kind='moof' then SawMoof:=True else if Kind='mdat' then SawMdat:=True;
      end;
      Inc(Position,Size);
    end;
    if IsInitialization and not (SawFtyp and SawMoov) then raise EHLSUnsupported.Create('hls-invalid-mp4-map');
    if not IsInitialization and not (SawMoof and SawMdat) then raise EHLSUnsupported.Create('hls-invalid-mp4-fragment');
  finally Input.Free;end;
end;

procedure SaveCheckpoint(const State,Fingerprint:string;const Segments:TArray<TSegmentCheckpoint>);
begin
  var Root:=TJSONObject.Create;
  try
    Root.AddPair('format','vlc-hls-resume-1');Root.AddPair('manifest_hash',Fingerprint);
    var Rows:=TJSONArray.Create;Root.AddPair('segments',Rows);
    for var Segment in Segments do
    begin
      var Row:=TJSONObject.Create;Rows.AddElement(Row);
      Row.AddPair('bytes',IntToStr(Segment.Bytes));Row.AddPair('sha256',Segment.SHA256);
    end;
    var Data:=ProtectIPTVData(TEncoding.UTF8.GetBytes(Root.ToJSON),True,MaxManifestBytes);
    if Length(Data)=0 then raise EHLSUnavailable.Create('hls-state-protection-failed');
    var Temp:=State+'.tmp';
    try
      var Output:=TFileStream.Create(Temp,fmCreate);
      try
        Output.WriteBuffer(Data[0],Length(Data));
        if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
      finally Output.Free;end;
      if not MoveFileEx(PChar(Temp),PChar(State),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    finally if TFile.Exists(Temp) then TFile.Delete(Temp);end;
  finally Root.Free;end;
end;

function LoadCheckpoint(const State,Part,Fingerprint:string;SegmentCount:Integer;
  const Pause:TFunc<Boolean>):TArray<TSegmentCheckpoint>;
begin
  Result:=nil;
  if not TFile.Exists(State) then
  begin
    if TFile.Exists(Part) and (TFile.GetSize(Part)>0) then raise EHLSInvalid.Create('hls-partial-without-checkpoint');
    Exit;
  end;
  if not TFile.Exists(Part) or (TFile.GetSize(State)>MaxManifestBytes) then raise EHLSInvalid.Create('hls-invalid-checkpoint');
  var Data:=ProtectIPTVData(TFile.ReadAllBytes(State),False,MaxManifestBytes);
  if Length(Data)=0 then raise EHLSInvalid.Create('hls-invalid-checkpoint');
  var Root:=TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Data));
  try
    if not (Root is TJSONObject) or (Root.GetValue<string>('format','')<>'vlc-hls-resume-1') or
      (Root.GetValue<string>('manifest_hash','')<>Fingerprint) then raise EHLSInvalid.Create('hls-manifest-changed');
    var Rows:=Root.FindValue('segments');
    if not (Rows is TJSONArray) or (TJSONArray(Rows).Count>SegmentCount) then raise EHLSInvalid.Create('hls-invalid-checkpoint');
    SetLength(Result,TJSONArray(Rows).Count);
    var Input:=TFileStream.Create(Part,fmOpenReadWrite or fmShareExclusive);
    try
      var Committed:Int64:=0;
      for var I:=0 to High(Result) do
      begin
        var Row:=TJSONArray(Rows).Items[I];
        Result[I].Bytes:=StrToInt64Def(Row.GetValue<string>('bytes',''),-1);
        Result[I].SHA256:=Row.GetValue<string>('sha256','');
        if (Result[I].Bytes<=0) or (Result[I].Bytes>MaxSegmentBytes) or
          not TRegEx.IsMatch(Result[I].SHA256,'\A[0-9a-fA-F]{64}\z') then raise EHLSInvalid.Create('hls-invalid-checkpoint');
        Inc(Committed,Result[I].Bytes);
        if (Committed>MaxOutputBytes) or (Committed>Input.Size) or
          not SameText(Result[I].SHA256,HashRange(Input,Result[I].Bytes,Pause)) then
          raise EHLSInvalid.Create('hls-partial-integrity-failed');
      end;
      // A crash after append but before checkpoint may leave one uncommitted
      // tail. Verify every committed segment before discarding that tail.
      if Input.Size<>Committed then
      begin Input.Size:=Committed;if not FlushFileBuffers(Input.Handle) then RaiseLastOSError;end;
    finally Input.Free;end;
  finally Root.Free;end;
end;

function DownloadHLSVOD(HTTP:THTTPClient;const URL,Target,ExpectedSHA256:string;
  const Resolve:TFunc<string>;const Pause:TFunc<Boolean>;const Throttle:TProc<Integer>;
  const Progress:THLSProgress;const Details:THLSDetails;out ReasonCode:string):THLSResult;
var Retries:Integer;Committed:Int64;Checkpoints:TArray<TSegmentCheckpoint>;
    Manifest:THLSManifest;CurrentURL,Part,State,SegmentTemp:string;
  procedure Status(const Code:string);
  begin if Assigned(Details) then Details(Code,Length(Checkpoints),Length(Manifest.Segments));end;
  procedure WaitRetry;
  begin
    Inc(Retries);if Retries>2 then raise EHLSUnavailable.Create('hls-retry-limit');
    for var I:=1 to Retries*20 do begin CheckPause(Pause);Sleep(50);end;
  end;
  function GetResource(const Address:string; Destination:TStream; const Headers:TNetHeaders):IHTTPResponse;
  var Isolated:THTTPClient;
  begin
    if IsSameHTTPOrigin(URL,Address) then Exit(HTTP.Get(Address,Destination,Headers));
    // A provider can reference an HTTPS CDN, but its Cookie, Authorization,
    // Referer and other custom headers must never cross that origin boundary.
    Isolated:=THTTPClient.Create;
    try
      Isolated.HandleRedirects:=False;Isolated.ConnectionTimeout:=HTTP.ConnectionTimeout;
      Isolated.ResponseTimeout:=HTTP.ResponseTimeout;Isolated.UserAgent:=HTTP.UserAgent;
      Isolated.OnReceiveData:=HTTP.OnReceiveData;
      Result:=Isolated.Get(Address,Destination,Headers);
    finally Isolated.OnReceiveData:=nil;Isolated.Free;end;
  end;
  function FetchManifest(const Address:string):THLSManifest;
  begin
    repeat
      CheckPause(Pause);
      var Data:=TManifestStream.Create;
      try
        Data.Pause:=Pause;Data.Throttle:=Throttle;
        var Reply:IHTTPResponse;
        try Reply:=GetResource(Address,Data,[TNameValuePair.Create('Accept-Encoding','identity')]);
        except
          CheckPause(Pause);
          if Data.Exceeded then raise EHLSUnsupported.Create('hls-manifest-limit');
          raise;
        end;
        CheckPause(Pause);
        if (Reply.StatusCode=401) or (Reply.StatusCode=403) then raise EHLSAuth.Create('hls-auth-expired');
        if (Reply.StatusCode=429) or (Reply.StatusCode=500) or (Reply.StatusCode=502) or
          (Reply.StatusCode=503) or (Reply.StatusCode=504) then begin WaitRetry;Continue;end;
        if (Reply.StatusCode>=300) and (Reply.StatusCode<400) then raise EHLSUnsupported.Create('hls-redirect-unsupported');
        if (Reply.StatusCode<>200) or (Data.Size=0) or
          ((Reply.ContentLength>=0) and (Reply.ContentLength<>Data.Size)) then raise EHLSUnavailable.Create('hls-manifest-http-failed');
        if (Reply.HeaderValue['Content-Encoding']<>'') and not SameText(Reply.HeaderValue['Content-Encoding'],'identity') then
          raise EHLSUnsupported.Create('hls-content-encoding-unsupported');
        var Bytes:TBytes;SetLength(Bytes,Data.Size);Data.Position:=0;Data.ReadBuffer(Bytes[0],Length(Bytes));
        var UTF8:=TUTF8Encoding.Create(False);var Text:string;
        try Text:=UTF8.GetString(Bytes);finally UTF8.Free;end;
        var Reason:string;
        if not ParseHLSPlaylist(Text,Address,Result,Reason) then raise EHLSUnsupported.Create(Reason);
        Exit;
      finally Data.Free;end;
    until False;
  end;
  procedure FetchSegment(const Address:string; const Range:THLSByteRange; IsInitialization:Boolean);
  begin
    repeat
      CheckPause(Pause);
      var FreeBytes,VolumeBytes:Int64;
      if not GetDiskFreeSpaceEx(PChar(ExtractFileDir(Target)),FreeBytes,VolumeBytes,nil) or
        (FreeBytes<=StorageReserve) then raise EHLSUnavailable.Create('hls-storage-low');
      var Output:=TSegmentStream.Create(SegmentTemp,fmCreate);
      try
        Output.Pause:=Pause;Output.Throttle:=Throttle;Output.Progress:=Progress;Output.Committed:=Committed;
        Output.Limit:=Min(MaxSegmentBytes,Min(FreeBytes-StorageReserve,MaxOutputBytes-Committed));
        if Range.Count>0 then Output.Limit:=Min(Output.Limit,Range.Count);
        var Headers:TNetHeaders:=[TNameValuePair.Create('Accept-Encoding','identity')];
        if Range.Count>0 then Headers:=Headers+[TNameValuePair.Create('Range',
          'bytes='+IntToStr(Range.Offset)+'-'+IntToStr(Range.Offset+Range.Count-1))];
        var Reply:IHTTPResponse;
        try Reply:=GetResource(Address,Output,Headers);
        except
          CheckPause(Pause);
          if Output.Exceeded then raise EHLSUnavailable.Create('hls-segment-or-storage-limit');
          raise;
        end;
        CheckPause(Pause);
        if (Reply.StatusCode=401) or (Reply.StatusCode=403) then raise EHLSAuth.Create('hls-auth-expired');
        if (Reply.StatusCode=429) or (Reply.StatusCode=500) or (Reply.StatusCode=502) or
          (Reply.StatusCode=503) or (Reply.StatusCode=504) then begin WaitRetry;Continue;end;
        if (Reply.StatusCode>=300) and (Reply.StatusCode<400) then raise EHLSUnsupported.Create('hls-redirect-unsupported');
        var ExpectedStatus:=200;if Range.Count>0 then ExpectedStatus:=206;
        if (Reply.StatusCode<>ExpectedStatus) or (Output.Size<=0) or
          ((Reply.ContentLength>=0) and (Reply.ContentLength<>Output.Size)) then raise EHLSUnavailable.Create('hls-segment-http-failed');
        if (Reply.HeaderValue['Content-Encoding']<>'') and not SameText(Reply.HeaderValue['Content-Encoding'],'identity') then
          raise EHLSUnsupported.Create('hls-content-encoding-unsupported');
        if Range.Count>0 then
        begin
          var Match:=TRegEx.Match(Reply.HeaderValue['Content-Range'],'\Abytes ([0-9]+)-([0-9]+)/([0-9]+|\*)\z');
          if not Match.Success or (Output.Size<>Range.Count) or
            (StrToInt64Def(Match.Groups[1].Value,-1)<>Range.Offset) or
            (StrToInt64Def(Match.Groups[2].Value,-1)<>Range.Offset+Range.Count-1) or
            ((Match.Groups[3].Value<>'*') and
             (StrToInt64Def(Match.Groups[3].Value,-1)<Range.Offset+Range.Count)) then
            raise EHLSInvalid.Create('hls-range-response-mismatch');
        end;
        if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
      finally Output.Free;end;
      if Manifest.FragmentedMP4 then ValidateMP4Fragment(SegmentTemp,IsInitialization,Pause)
      else ValidateTS(SegmentTemp,Pause);Exit;
    until False;
  end;
  procedure Run;
  begin
    Manifest:=FetchManifest(CurrentURL);
    if Manifest.VariantURL<>'' then
    begin
      Manifest:=FetchManifest(Manifest.VariantURL);
      if Manifest.VariantURL<>'' then raise EHLSUnsupported.Create('hls-nested-master-unsupported');
    end;
    if Manifest.FragmentedMP4 and not SameText(ExtractFileExt(Target),'.mp4') then
      raise EHLSUnsupported.Create('hls-fmp4-requires-mp4-output');
    if not Manifest.FragmentedMP4 and not SameText(ExtractFileExt(Target),'.ts') then
      raise EHLSUnsupported.Create('hls-ts-requires-ts-output');
    Checkpoints:=LoadCheckpoint(State,Part,Manifest.Fingerprint,Length(Manifest.Segments),Pause);
    Committed:=0;for var Segment in Checkpoints do Inc(Committed,Segment.Bytes);
    Status('');if Assigned(Progress) then Progress(Committed,-1);
    if not TFile.Exists(Part) then
    begin var Empty:=TFileStream.Create(Part,fmCreate);Empty.Free;SaveCheckpoint(State,Manifest.Fingerprint,Checkpoints);end;
    for var I:=Length(Checkpoints) to High(Manifest.Segments) do
    begin
      FetchSegment(Manifest.Segments[I],Manifest.Ranges[I],Manifest.FragmentedMP4 and (I=0));CheckPause(Pause);
      var SegmentSize:=TFile.GetSize(SegmentTemp);var FreeBytes,VolumeBytes:Int64;
      if (Committed+SegmentSize>MaxOutputBytes) or
        not GetDiskFreeSpaceEx(PChar(ExtractFileDir(Target)),FreeBytes,VolumeBytes,nil) or
        (FreeBytes<SegmentSize+StorageReserve) then raise EHLSUnavailable.Create('hls-storage-low');
      var Input:=TFileStream.Create(SegmentTemp,fmOpenRead or fmShareDenyWrite);
      try
        var Digest:=HashRange(Input,Input.Size,Pause);Input.Position:=0;
        var Output:=TFileStream.Create(Part,fmOpenReadWrite or fmShareExclusive);
        try
          if Output.Size<>Committed then raise EHLSInvalid.Create('hls-partial-size-changed');
          Output.Position:=Committed;var Buffer:TBytes;SetLength(Buffer,64*1024);
          while Input.Position<Input.Size do
          begin
            CheckPause(Pause);var Count:=Input.Read(Buffer[0],Length(Buffer));
            if Count<=0 then raise EHLSInvalid.Create('hls-segment-truncated');
            Output.WriteBuffer(Buffer[0],Count);
          end;
          if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
        finally Output.Free;end;
        var Saved:=Default(TSegmentCheckpoint);Saved.Bytes:=SegmentSize;Saved.SHA256:=Digest;
        Checkpoints:=Checkpoints+[Saved];Inc(Committed,SegmentSize);
        SaveCheckpoint(State,Manifest.Fingerprint,Checkpoints);
      finally Input.Free;end;
      TFile.Delete(SegmentTemp);Status('');if Assigned(Progress) then Progress(Committed,-1);
    end;
    CheckPause(Pause);
    if ExpectedSHA256<>'' then
    begin
      var Input:=TFileStream.Create(Part,fmOpenRead or fmShareDenyWrite);
      try if not SameText(ExpectedSHA256,HashRange(Input,Input.Size,Pause)) then raise EHLSInvalid.Create('hls-output-digest-mismatch');
      finally Input.Free;end;
    end;
    CheckPause(Pause);
    if not MoveFileEx(PChar(Part),PChar(Target),MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    // A completed file is not downgraded because stale checkpoint cleanup fails.
    try if TFile.Exists(State) then TFile.Delete(State);except end;
    if Assigned(Progress) then Progress(Committed,Committed);Status('');
  end;
begin
  Result:=hrUnavailable;ReasonCode:='';Retries:=0;Committed:=0;
  Checkpoints:=nil;Manifest:=Default(THLSManifest);CurrentURL:=URL;
  Part:=Target+'.part';State:=Target+'.hls.state';SegmentTemp:=Target+'.segment.tmp';
  try
    try
      if (HTTP=nil) or not IsHTTPReference(URL) or not TPath.IsPathRooted(Target) then
        raise EHLSInvalid.Create('hls-invalid-input');
      HTTP.HandleRedirects:=False;
      var Renewed:=False;
      repeat
        try Run;Result:=hrComplete;Break;
        except
          on E:EHLSAuth do
          begin
            if Renewed or not Assigned(Resolve) then raise EHLSUnavailable.Create('hls-auth-expired');
            CheckPause(Pause);Renewed:=True;var Fresh:=Resolve();
            if not IsSameHTTPOrigin(URL,Fresh) or (Fresh=CurrentURL) then raise EHLSUnavailable.Create('hls-auth-renewal-failed');
            CurrentURL:=Fresh;
          end;
        end;
      until False;
    except
      on E:EAbort do begin Result:=hrPaused;ReasonCode:='hls-paused';end;
      on E:EHLSUnsupported do begin Result:=hrUnsupported;ReasonCode:=E.Message;end;
      on E:EHLSInvalid do begin Result:=hrInvalid;ReasonCode:=E.Message;end;
      on E:EHLSUnavailable do begin Result:=hrUnavailable;ReasonCode:=E.Message;end;
      on E:Exception do
      begin
        if Assigned(Pause) and Pause() then begin Result:=hrPaused;ReasonCode:='hls-paused';end
        else begin Result:=hrUnavailable;ReasonCode:='hls-transfer-failed';end;
      end;
    end;
  finally
    try if TFile.Exists(SegmentTemp) then TFile.Delete(SegmentTemp);except end;
    if Result<>hrComplete then begin Status(ReasonCode);if Assigned(Progress) then Progress(Committed,-1);end;
  end;
end;

end.
