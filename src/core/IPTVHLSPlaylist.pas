unit IPTVHLSPlaylist;

interface

uses System.SysUtils;

type
  TIPTVHLSRange=record
    Offset,Count:Int64; // Count=-1 means a complete resource.
  end;
  TIPTVHLSKey=record
    AES128:Boolean;
    URL:string;
    IV:TBytes;
    ExplicitIV:Boolean;
  end;
  TIPTVHLSSegment=record
    URL,MapURL:string;
    Range,MapRange:TIPTVHLSRange;
    Key,MapKey:TIPTVHLSKey;
    DurationMS,Sequence,DiscontinuitySequence,MapSequence:Int64;
    Discontinuity,Gap:Boolean;
  end;
  TIPTVHLSVariant=record
    URL,AudioGroup,VideoGroup:string;
    Bandwidth:Int64;
  end;
  TIPTVHLSRendition=record
    Kind,GroupID,Name,URL:string;
    IsDefault,AutoSelect:Boolean;
  end;
  TIPTVHLSPlaylist=record
    Master,EndList,Independent:Boolean;
    TargetDuration:Integer;
    MediaSequence,DiscontinuitySequence,DurationMS:Int64;
    Segments:TArray<TIPTVHLSSegment>;
    Variants:TArray<TIPTVHLSVariant>;
    Renditions:TArray<TIPTVHLSRendition>;
  end;

// RFC 8216 parser shared by the production local staging adapter and native
// fixtures. It never performs IO. All returned remote references are HTTP(S),
// with no control characters, embedded credentials or HTTPS downgrade.
function ParseIPTVHLSPlaylist(const Text,BaseURL:string;
  out Playlist:TIPTVHLSPlaylist;out ErrorCode:string):Boolean;
function IPTVHLSReference(const BaseURL,Value:string):string;

implementation

uses System.Classes, System.StrUtils, System.Math, System.RegularExpressions,
  System.Generics.Collections, System.Net.URLClient, IPTVCatalogSupport,
  IPTVHLSCrypto;

type EHLSParse=class(Exception);

function IPTVHLSReference(const BaseURL,Value:string):string;
begin
  if (Value='') or (Length(Value)>16384) or
    TRegEx.IsMatch(Value,'[\x00-\x20\x7f]') or (Pos('{$',Value)>0) then
    raise EHLSParse.Create('hls-invalid-reference');
  Result:=ResolveCatalogReference(BaseURL,Value);
  if (Length(Result)>16384) or not IsHTTPReference(Result) or
    (Pos('#',Result)>0) or (StartsText('https://',BaseURL) and not StartsText('https://',Result)) then
    raise EHLSParse.Create('hls-invalid-or-downgrade-reference');
  var URI:=TURI.Create(Result);
  if (URI.Host='') or (URI.UserName<>'') or (URI.Password<>'') then
    raise EHLSParse.Create('hls-userinfo-not-supported');
end;

function Attributes(const Text:string):TDictionary<string,string>;
begin
  Result:=TDictionary<string,string>.Create;
  try
    var I:=1;
    while I<=Length(Text) do
    begin
      var Start:=I;
      while (I<=Length(Text)) and (Text[I]<>'=') do Inc(I);
      if I>Length(Text) then raise EHLSParse.Create('hls-invalid-attributes');
      var Key:=Copy(Text,Start,I-Start);
      if not TRegEx.IsMatch(Key,'\A[A-Z0-9-]{1,64}\z') or Result.ContainsKey(Key) then
        raise EHLSParse.Create('hls-invalid-attributes');
      Inc(I);if I>Length(Text) then raise EHLSParse.Create('hls-invalid-attributes');
      var Value:string;
      if Text[I]='"' then
      begin
        Inc(I);Start:=I;
        while (I<=Length(Text)) and (Text[I]<>'"') do Inc(I);
        if I>Length(Text) then raise EHLSParse.Create('hls-invalid-attributes');
        Value:=Copy(Text,Start,I-Start);Inc(I);
      end
      else
      begin
        Start:=I;while (I<=Length(Text)) and (Text[I]<>',') do Inc(I);
        Value:=Copy(Text,Start,I-Start);
      end;
      if Value='' then raise EHLSParse.Create('hls-empty-attribute');
      Result.Add(Key,Value);
      if I<=Length(Text) then
      begin
        if Text[I]<>',' then raise EHLSParse.Create('hls-invalid-attributes');
        Inc(I);if I>Length(Text) then raise EHLSParse.Create('hls-invalid-attributes');
      end;
    end;
  except Result.Free;raise;end;
end;

function Attribute(A:TDictionary<string,string>;const Name:string):string;
begin if not A.TryGetValue(Name,Result) then Result:='';end;

function Number(const Text,ErrorCode:string;Maximum:Int64):Int64;
begin
  if not TRegEx.IsMatch(Text,'\A[0-9]{1,19}\z') or not TryStrToInt64(Text,Result) or
    (Result<0) or (Result>Maximum) then raise EHLSParse.Create(ErrorCode);
end;

function ByteRange(const Text,URL,PreviousURL:string;const Previous:TIPTVHLSRange):TIPTVHLSRange;
begin
  Result:=Default(TIPTVHLSRange);Result.Count:=-1;
  if Text='' then Exit;
  if not TRegEx.IsMatch(Text,'\A[0-9]{1,12}(?:@[0-9]{1,19})?\z') then
    raise EHLSParse.Create('hls-invalid-range');
  var At:=Pos('@',Text);var CountText:=Text;
  if At>0 then CountText:=Copy(Text,1,At-1);
  Result.Count:=Number(CountText,'hls-range-limit',64*Int64(1024)*1024);
  if Result.Count=0 then raise EHLSParse.Create('hls-empty-range');
  if At>0 then Result.Offset:=Number(Copy(Text,At+1,MaxInt),'hls-range-overflow',High(Int64)-Result.Count)
  else
  begin
    if (URL<>PreviousURL) or (Previous.Count<=0) or
      (Previous.Offset>High(Int64)-Previous.Count-Result.Count) then
      raise EHLSParse.Create('hls-invalid-implicit-range');
    Result.Offset:=Previous.Offset+Previous.Count;
  end;
end;

function ReadKey(A:TDictionary<string,string>;const BaseURL:string):TIPTVHLSKey;
begin
  Result:=Default(TIPTVHLSKey);
  var Method:=Attribute(A,'METHOD');
  if Method='NONE' then
  begin
    if A.Count<>1 then raise EHLSParse.Create('hls-invalid-none-key');
    Exit;
  end;
  if (Method<>'AES-128') or
    ((Attribute(A,'KEYFORMAT')<>'') and (Attribute(A,'KEYFORMAT')<>'identity')) or
    ((Attribute(A,'KEYFORMATVERSIONS')<>'') and (Attribute(A,'KEYFORMATVERSIONS')<>'1')) then
    raise EHLSParse.Create('hls-drm-or-key-format-not-supported');
  Result.AES128:=True;Result.URL:=IPTVHLSReference(BaseURL,Attribute(A,'URI'));
  var IV:=Attribute(A,'IV');Result.ExplicitIV:=IV<>'';
  if Result.ExplicitIV then Result.IV:=ParseIPTVHLSIV(IV);
end;

function ParseIPTVHLSPlaylist(const Text,BaseURL:string;
  out Playlist:TIPTVHLSPlaylist;out ErrorCode:string):Boolean;
begin
  Result:=False;Playlist:=Default(TIPTVHLSPlaylist);ErrorCode:='';
  try
    if (Length(Text)>1024*1024) or TRegEx.IsMatch(Text,'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]') then
      raise EHLSParse.Create('hls-manifest-limit-or-control');
    IPTVHLSReference(BaseURL,BaseURL);
    var Lines:=TStringList.Create;
    try
      Lines.Text:=Text;
      if (Lines.Count=0) or (Lines.Count>20000) or (Trim(Lines[0])<>'#EXTM3U') then
        raise EHLSParse.Create('hls-invalid-header');
      var PendingVariant:=Default(TIPTVHLSVariant);var HasVariant:=False;
      var PendingDuration:Int64:=-1;var PendingRange:='';var Discontinuity:=False;var Gap:=False;
      var Key:=Default(TIPTVHLSKey);var MapKey:=Key;
      var MapURL:='';var MapRange:=Default(TIPTVHLSRange);MapRange.Count:=-1;var MapSequence:Int64:=0;
      var PreviousURL:='';var PreviousRange:=MapRange;
      var Sequence:Int64:=0;var DiscontinuitySequence:Int64:=0;
      var SawSequence:=False;var SawDiscontinuitySequence:=False;var SawTarget:=False;
      var FS:=TFormatSettings.Create;FS.DecimalSeparator:='.';FS.ThousandSeparator:=#0;
      for var I:=1 to Lines.Count-1 do
      begin
        var Line:=Trim(Lines[I]);if Line='' then Continue;
        if Length(Line)>16384 then raise EHLSParse.Create('hls-line-limit');
        if Line[1]<>'#' then
        begin
          if Playlist.EndList then raise EHLSParse.Create('hls-content-after-end');
          if HasVariant then
          begin
            if Length(Playlist.Segments)>0 then raise EHLSParse.Create('hls-master-media-mixed');
            PendingVariant.URL:=IPTVHLSReference(BaseURL,Line);
            if Length(Playlist.Variants)>=64 then raise EHLSParse.Create('hls-variant-limit');
            Playlist.Variants:=Playlist.Variants+[PendingVariant];HasVariant:=False;
            Playlist.Master:=True;Continue;
          end;
          if Playlist.Master or (PendingDuration<0) or (Length(Playlist.Segments)>=4096) then
            raise EHLSParse.Create('hls-invalid-segment-or-limit');
          var Segment:=Default(TIPTVHLSSegment);
          Segment.URL:=IPTVHLSReference(BaseURL,Line);
          Segment.Range:=ByteRange(PendingRange,Segment.URL,PreviousURL,PreviousRange);
          Segment.DurationMS:=PendingDuration;Segment.Sequence:=Sequence;
          if Sequence=High(Int64) then raise EHLSParse.Create('hls-sequence-overflow');
          Inc(Sequence);Segment.Discontinuity:=Discontinuity;Segment.Gap:=Gap;
          Segment.DiscontinuitySequence:=DiscontinuitySequence;
          Segment.Key:=Key;
          if Key.AES128 and not Key.ExplicitIV then Segment.Key.IV:=IPTVHLSSequenceIV(Segment.Sequence);
          Segment.MapURL:=MapURL;Segment.MapRange:=MapRange;Segment.MapKey:=MapKey;Segment.MapSequence:=MapSequence;
          Playlist.Segments:=Playlist.Segments+[Segment];
          Inc(Playlist.DurationMS,PendingDuration);
          if Playlist.DurationMS>24*Int64(60)*60*1000 then raise EHLSParse.Create('hls-duration-limit');
          PreviousURL:=Segment.URL;PreviousRange:=Segment.Range;
          PendingDuration:=-1;PendingRange:='';Discontinuity:=False;Gap:=False;
          Continue;
        end;
        if StartsText('#EXT-X-STREAM-INF:',Line) then
        begin
          if HasVariant or (PendingDuration>=0) then raise EHLSParse.Create('hls-incomplete-uri');
          var A:=Attributes(Copy(Line,19,MaxInt));
          try
            PendingVariant:=Default(TIPTVHLSVariant);
            PendingVariant.Bandwidth:=Number(Attribute(A,'BANDWIDTH'),'hls-invalid-bandwidth',1000000000);
            if PendingVariant.Bandwidth=0 then raise EHLSParse.Create('hls-invalid-bandwidth');
            PendingVariant.AudioGroup:=Attribute(A,'AUDIO');PendingVariant.VideoGroup:=Attribute(A,'VIDEO');
            HasVariant:=True;Playlist.Master:=True;
          finally A.Free;end;
        end
        else if StartsText('#EXT-X-MEDIA:',Line) then
        begin
          var A:=Attributes(Copy(Line,14,MaxInt));
          try
            var R:=Default(TIPTVHLSRendition);R.Kind:=Attribute(A,'TYPE');
            if (R.Kind<>'AUDIO') and (R.Kind<>'VIDEO') and (R.Kind<>'SUBTITLES') and (R.Kind<>'CLOSED-CAPTIONS') then
              raise EHLSParse.Create('hls-invalid-rendition');
            R.GroupID:=Attribute(A,'GROUP-ID');R.Name:=Attribute(A,'NAME');
            if (R.GroupID='') or (R.Name='') then raise EHLSParse.Create('hls-invalid-rendition');
            R.IsDefault:=Attribute(A,'DEFAULT')='YES';R.AutoSelect:=Attribute(A,'AUTOSELECT')='YES';
            var U:=Attribute(A,'URI');if U<>'' then R.URL:=IPTVHLSReference(BaseURL,U);
            if Length(Playlist.Renditions)>=128 then raise EHLSParse.Create('hls-rendition-limit');
            Playlist.Renditions:=Playlist.Renditions+[R];Playlist.Master:=True;
          finally A.Free;end;
        end
        else if StartsText('#EXTINF:',Line) then
        begin
          if PendingDuration>=0 then raise EHLSParse.Create('hls-incomplete-segment');
          var Duration:=Copy(Line,9,MaxInt);var Comma:=Pos(',',Duration);
          if Comma>0 then Duration:=Copy(Duration,1,Comma-1);
          var Seconds:Double;
          if not TRegEx.IsMatch(Duration,'\A[0-9]{1,6}(?:\.[0-9]{1,9})?\z') or
            not TryStrToFloat(Duration,Seconds,FS) or (Seconds<=0) or (Seconds>3600) then
            raise EHLSParse.Create('hls-invalid-duration');
          PendingDuration:=Max(Int64(1),Round(Seconds*1000));
        end
        else if StartsText('#EXT-X-TARGETDURATION:',Line) then
        begin
          if SawTarget then raise EHLSParse.Create('hls-duplicate-target');SawTarget:=True;
          Playlist.TargetDuration:=Number(Copy(Line,23,MaxInt),'hls-target-limit',3600);
          if Playlist.TargetDuration=0 then raise EHLSParse.Create('hls-invalid-target');
        end
        else if StartsText('#EXT-X-MEDIA-SEQUENCE:',Line) then
        begin
          if SawSequence or (Length(Playlist.Segments)>0) then raise EHLSParse.Create('hls-invalid-media-sequence');
          SawSequence:=True;Sequence:=Number(Copy(Line,23,MaxInt),'hls-invalid-media-sequence',High(Int64)-4096);
          Playlist.MediaSequence:=Sequence;
        end
        else if StartsText('#EXT-X-DISCONTINUITY-SEQUENCE:',Line) then
        begin
          if SawDiscontinuitySequence or (Length(Playlist.Segments)>0) or Discontinuity then
            raise EHLSParse.Create('hls-invalid-discontinuity-sequence');
          SawDiscontinuitySequence:=True;
          DiscontinuitySequence:=Number(Copy(Line,31,MaxInt),'hls-discontinuity-limit',High(Int64)-4096);
          Playlist.DiscontinuitySequence:=DiscontinuitySequence;
        end
        else if Line='#EXT-X-DISCONTINUITY' then
        begin
          if Discontinuity then raise EHLSParse.Create('hls-duplicate-discontinuity');
          Discontinuity:=True;Inc(DiscontinuitySequence);
        end
        else if StartsText('#EXT-X-BYTERANGE:',Line) then
        begin
          if PendingRange<>'' then raise EHLSParse.Create('hls-duplicate-range');
          PendingRange:=Copy(Line,18,MaxInt);
        end
        else if StartsText('#EXT-X-KEY:',Line) or StartsText('#EXT-X-SESSION-KEY:',Line) then
        begin
          var IsSession:=StartsText('#EXT-X-SESSION-KEY:',Line);
          var Value:=Copy(Line,12,MaxInt);if IsSession then Value:=Copy(Line,20,MaxInt);
          var A:=Attributes(Value);
          try var Read:=ReadKey(A,BaseURL);if not IsSession then Key:=Read;
          finally A.Free;end;
        end
        else if StartsText('#EXT-X-MAP:',Line) then
        begin
          var A:=Attributes(Copy(Line,12,MaxInt));
          try
            var U:=IPTVHLSReference(BaseURL,Attribute(A,'URI'));
            MapRange:=ByteRange(Attribute(A,'BYTERANGE'),U,MapURL,MapRange);MapURL:=U;MapSequence:=Sequence;
            MapKey:=Key;
            if MapKey.AES128 and not MapKey.ExplicitIV then raise EHLSParse.Create('hls-encrypted-map-needs-iv');
          finally A.Free;end;
        end
        else if Line='#EXT-X-ENDLIST' then
        begin
          if Playlist.EndList or (PendingDuration>=0) or HasVariant then raise EHLSParse.Create('hls-invalid-end');
          Playlist.EndList:=True;
        end
        else if Line='#EXT-X-INDEPENDENT-SEGMENTS' then Playlist.Independent:=True
        else if Line='#EXT-X-GAP' then Gap:=True
        else if Line='#EXT-X-I-FRAMES-ONLY' then raise EHLSParse.Create('hls-iframe-only-not-playable')
        else if StartsText('#EXT-X-SKIP:',Line) or StartsText('#EXT-X-DEFINE:',Line) then
          raise EHLSParse.Create('hls-full-nonvariable-playlist-required')
        // I-frame variants and LL-HLS partial resources are not selected; full
        // EXTINF segments remain ordinary RFC 8216-compatible playback.
        else if StartsText('#EXT-X-I-FRAME-STREAM-INF:',Line) or
          StartsText('#EXT-X-PART:',Line) or StartsText('#EXT-X-PRELOAD-HINT:',Line) or
          StartsText('#EXT-X-RENDITION-REPORT:',Line) or StartsText('#EXT-X-SESSION-DATA:',Line) then
          Continue
        else if Pos('URI=',Line)>0 then raise EHLSParse.Create('hls-unknown-resource-tag');
      end;
      if HasVariant or (PendingDuration>=0) or (PendingRange<>'') then raise EHLSParse.Create('hls-truncated-manifest');
      if Playlist.Master then
      begin
        if (Length(Playlist.Variants)=0) or (Length(Playlist.Segments)>0) or Playlist.EndList then
          raise EHLSParse.Create('hls-invalid-master');
      end
      else if not SawTarget or (Length(Playlist.Segments)=0) then raise EHLSParse.Create('hls-empty-media');
    finally Lines.Free;end;
    Result:=True;
  except
    on E:EHLSParse do ErrorCode:=E.Message;
    on E:EConvertError do ErrorCode:='hls-invalid-value';
    on E:Exception do ErrorCode:='hls-invalid-manifest';
  end;
  if not Result then Playlist:=Default(TIPTVHLSPlaylist);
end;

end.
