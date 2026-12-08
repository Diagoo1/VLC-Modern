unit IPTVLiveSupport;

interface

uses System.SysUtils, IPTVCatalogSupport, IPTVPlaybackCore;

function BuildM3UArchiveURL(const StreamURL: string; const Caps: TIPTVMediaCapabilities;
  StartUTC, EndUTC, NowUTC: Int64; out URL: string): Boolean;
function BuildXtreamArchiveURL(const PlaylistURL, ProviderID: string; ArchiveDays: Integer;
  StartUTC, EndUTC, NowUTC: Int64; ServerOffsetMinutes: Integer; Legacy: Boolean;
  out URL: string): Boolean;

function BuildXtreamArchiveVariant(const PlaylistURL,ProviderID:string;ArchiveDays:Integer;
  StartUTC,EndUTC,NowUTC:Int64;ServerOffsetMinutes:Integer;const Format:string;
  out URL:string):Boolean;
// Worker-only. The caller transfers a held stream lease after stopping its old
// origin player; a bounded GET probe never overlaps another stream for that
// owner. Cancel/revalidate the source before accepting the returned URL.
function ResolveXtreamArchiveURL(const PlaylistURL,ProviderID:string;ArchiveDays:Integer;
  StartUTC,EndUTC,NowUTC:Int64;ServerOffsetMinutes:Integer;
  const AllowedFormats,Options:TArray<string>;const Lease:IIPTVConnectionLease;
  out URL,ReasonCode:string;const Cancel:TFunc<Boolean> = nil):Boolean;

implementation

uses System.DateUtils, System.StrUtils, System.RegularExpressions, System.NetEncoding, IPTVProviders, Winapi.Windows, System.Hash, System.SyncObjs,
  System.Generics.Collections, IPTVHTTPProbe;

type TArchiveFormatCache=record
  Format:string;Expires:UInt64;
end;
var FormatCache:TDictionary<string,TArchiveFormatCache>;FormatLock:TCriticalSection;

function InArchive(Days: Integer; StartUTC, EndUTC, NowUTC: Int64): Boolean;
begin
  Result := (Days>0) and (Days<=365) and (StartUTC>0) and (EndUTC>StartUTC) and
    (EndUTC<=NowUTC) and (NowUTC<=253402300799) and
    (NowUTC-StartUTC<=Int64(Days)*86400) and (EndUTC-StartUTC<=86400);
end;

function ShiftArchiveURL(const Target: string; StartUTC, NowUTC: Int64): string;
var Path, Query, Fragment: string; Parts: TArray<string>;
begin
  // Rewrite exact utc/lutc parameters without touching signed parameters or
  // putting the query behind a URL fragment. Duplicate old archive parameters
  // are removed so a provider cannot choose a stale first value.
  Path := Target; Fragment := '';
  var At := Pos('#',Path);
  if At>0 then begin Fragment := Copy(Path,At,MaxInt); Delete(Path,At,MaxInt); end;
  At := Pos('?',Path); Query := '';
  if At>0 then
  begin
    Parts := Copy(Path,At+1,MaxInt).Split(['&'],TStringSplitOptions.ExcludeEmpty);
    Delete(Path,At,MaxInt);
    for var Part in Parts do
    begin
      var EqualsAt := Pos('=',Part);
      var Key := Part;
      if EqualsAt>0 then Key := Copy(Part,1,EqualsAt-1);
      Key := TNetEncoding.URL.Decode(Key);
      if SameText(Key,'utc') or SameText(Key,'lutc') then Continue;
      if Query<>'' then Query := Query+'&';
      Query := Query+Part;
    end;
  end;
  if Query<>'' then Query := Query+'&';
  Result := Path+'?'+Query+'utc='+IntToStr(StartUTC)+'&lutc='+IntToStr(NowUTC)+Fragment;
end;

function BuildM3UArchiveURL(const StreamURL: string; const Caps: TIPTVMediaCapabilities;
  StartUTC, EndUTC, NowUTC: Int64; out URL: string): Boolean;
begin
  Result := False; URL := '';
  if not InArchive(Caps.ArchiveDays,StartUTC,EndUTC,NowUTC) or not IsHTTPReference(StreamURL) then Exit;
  var Template := Trim(Caps.CatchupTemplate);
  if not (SameText(Caps.CatchupMode,'default') or SameText(Caps.CatchupMode,'append') or
    SameText(Caps.CatchupMode,'shift') or (Caps.CatchupMode='')) then Exit;
  if Template='' then
  begin
    if not (SameText(Caps.CatchupMode,'shift') or (Caps.CatchupMode='')) then Exit;
    // Legacy playlists advertise only retention (tvg-rec/timeshift) or shift.
    // Their replay target is the live HTTP URL with utc/lutc query values.
    Template := ShiftArchiveURL(StreamURL,StartUTC,NowUTC);
  end
  else
  begin
    var StartToken := ContainsStr(Template,'{utc}') or ContainsStr(Template,'{start}') or
      ContainsStr(Template,'${start}');
    if not StartToken then
    begin
      if not IsHTTPReference(Template) then Exit;
      Template := ShiftArchiveURL(Template,StartUTC,NowUTC);
    end
    else
    begin
      for var Token in TArray<string>.Create('${start}','{start}','{utc}') do
        Template := StringReplace(Template,Token,IntToStr(StartUTC),[rfReplaceAll]);
      for var Token in TArray<string>.Create('${end}','{end}','{utcend}') do
        Template := StringReplace(Template,Token,IntToStr(EndUTC),[rfReplaceAll]);
      Template := StringReplace(Template,'${duration}',IntToStr(EndUTC-StartUTC),[rfReplaceAll]);
      Template := StringReplace(Template,'{duration}',IntToStr(EndUTC-StartUTC),[rfReplaceAll]);
      Template := StringReplace(Template,'{lutc}',IntToStr(NowUTC),[rfReplaceAll]);
      if Template.Contains('{') or Template.Contains('}') then Exit;
      if SameText(Caps.CatchupMode,'append') then
      begin
        if not (StartsStr('?',Template) or StartsStr('&',Template)) then Exit;
        var BaseURL := StreamURL; var Fragment := '';
        var FragmentAt := Pos('#',BaseURL);
        if FragmentAt>0 then
        begin Fragment := Copy(BaseURL,FragmentAt,MaxInt); Delete(BaseURL,FragmentAt,MaxInt); end;
        if StartsStr('?',Template) and BaseURL.Contains('?') then Template[1] := '&';
        if StartsStr('&',Template) and not BaseURL.Contains('?') then Template[1] := '?';
        Template := BaseURL+Template+Fragment;
      end
      else Template := ResolveCatalogReference(StreamURL,Template);
    end;
  end;
  if Template.Contains('{') or Template.Contains('}') then Exit;
  if not IsSameHTTPOrigin(StreamURL,Template) then Exit;
  URL := Template; Result := True;
end;

function BuildXtreamArchiveURL(const PlaylistURL, ProviderID: string; ArchiveDays: Integer;
  StartUTC, EndUTC, NowUTC: Int64; ServerOffsetMinutes: Integer; Legacy: Boolean;
  out URL: string): Boolean;
begin
  Result := False; URL := '';
  if not InArchive(ArchiveDays,StartUTC,EndUTC,NowUTC) or
    (Abs(Int64(ServerOffsetMinutes))>840) or not IsHTTPReference(PlaylistURL) then Exit;
  var Connection:TProviderConnection;
  var ID := Copy(ProviderID,Length('xtream/live/')+1,MaxInt);
  if not TryParseXtreamSource(PlaylistURL,Connection) or not StartsStr('xtream/live/',ProviderID) or
    not TRegEx.IsMatch(ID,'^[0-9]+$') then Exit;
  var Base := Connection.BaseURL;
  var Account := Connection.EncodedUsername;
  var Secret := Connection.EncodedPassword;
  var Duration := IntToStr((EndUTC-StartUTC+59) div 60);
  var Start := FormatDateTime('yyyy-mm-dd":"hh-nn',UnixToDateTime(StartUTC,True)+ServerOffsetMinutes/1440);
  if Legacy then
    URL := Base+'/streaming/timeshift.php?username='+Account+'&password='+Secret+
      '&stream='+ID+'&start='+TNetEncoding.URL.Encode(Start)+'&duration='+Duration
  else URL := Base+'/timeshift/'+Account+'/'+Secret+'/'+Duration+'/'+Start+'/'+ID+'.ts';
  if not IsSameHTTPOrigin(PlaylistURL,URL) then begin URL := ''; Exit; end;
  Result := True;
end;

function BuildXtreamArchiveVariant(const PlaylistURL,ProviderID:string;ArchiveDays:Integer;
  StartUTC,EndUTC,NowUTC:Int64;ServerOffsetMinutes:Integer;const Format:string;
  out URL:string):Boolean;
begin
  Result:=False;URL:='';
  if not ((Format='ts') or (Format='m3u8') or (Format='legacy')) then Exit;
  Result:=BuildXtreamArchiveURL(PlaylistURL,ProviderID,ArchiveDays,StartUTC,EndUTC,NowUTC,
    ServerOffsetMinutes,Format='legacy',URL);
  if Result and (Format='m3u8') then URL:=Copy(URL,1,Length(URL)-3)+'.m3u8';
end;

function ResolveXtreamArchiveURL(const PlaylistURL,ProviderID:string;ArchiveDays:Integer;
  StartUTC,EndUTC,NowUTC:Int64;ServerOffsetMinutes:Integer;
  const AllowedFormats,Options:TArray<string>;const Lease:IIPTVConnectionLease;
  out URL,ReasonCode:string;const Cancel:TFunc<Boolean>):Boolean;
var Candidates:TArray<string>;
  procedure Candidate(const Value:string);
  begin
    if not ((Value='ts') or (Value='m3u8') or (Value='legacy')) then Exit;
    for var Existing in Candidates do if Existing=Value then Exit;
    Candidates:=Candidates+[Value];
  end;
  function LooksLikeMedia(const Data:TBytes;const Format:string):Boolean;
  begin
    Result:=False;
    if Format='m3u8' then
    begin
      var Text:=TEncoding.UTF8.GetString(Data).TrimLeft([#$FEFF,#13,#10,' ',#9]);
      Exit(Text.StartsWith('#EXTM3U') and Text.Contains('#EXT'));
    end;
    if Length(Data)<5*188 then Exit;
    for var I:=0 to 4 do
      if (Data[I*188]<>$47) or ((Data[I*188+1] and $80)<>0) or
        ((Data[I*188+3] and $30)=0) then Exit;
    Result:=True;
  end;
begin
  Result:=False;URL:='';ReasonCode:='archive-unavailable';
  if Lease=nil then begin ReasonCode:='source-connection-lease-required';Exit;end;
  var Connection:TProviderConnection;
  if not TryParseXtreamSource(PlaylistURL,Connection) or
    not InArchive(ArchiveDays,StartUTC,EndUTC,NowUTC) then Exit;
  var OnlyLegacy:=(Length(AllowedFormats)=1) and SameText(AllowedFormats[0],'legacy');
  var Key:=THashSHA2.GetHashString(Connection.BaseURL+#0+Connection.Username+#0+ProviderID);
  FormatLock.Enter;
  try
    var Cached:TArchiveFormatCache;
    if not OnlyLegacy and FormatCache.TryGetValue(Key,Cached) and (Cached.Expires>GetTickCount64) then Candidate(Cached.Format);
  finally FormatLock.Leave;end;
  if not OnlyLegacy then Candidate(SelectXtreamLiveFormat(AllowedFormats,GetXtreamOutputPreference(PlaylistURL)));
  for var Format in AllowedFormats do Candidate(LowerCase(Format));
  if Length(AllowedFormats)=0 then begin Candidate('ts');Candidate('m3u8');end;
  Candidate('legacy');var Deadline:=GetTickCount64+30000;
  for var Format in Candidates do
  begin
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('Archive request cancelled.');
    if GetTickCount64>=Deadline then begin ReasonCode:='archive-probe-timeout';Exit;end;
    var Address:string;
    if not BuildXtreamArchiveVariant(PlaylistURL,ProviderID,ArchiveDays,StartUTC,EndUTC,NowUTC,
      ServerOffsetMinutes,Format,Address) then Continue;
    var Status:Integer:=0;var Data:TBytes;
    try
      Data:=ReadIPTVHTTPPrefix(Address,Options,4096,Status,
        function:Boolean
        begin Result:=(GetTickCount64>=Deadline) or (Assigned(Cancel) and Cancel());end);
    except
      on E:EAbort do
      begin
        if Assigned(Cancel) and Cancel() then raise;
        ReasonCode:='archive-probe-timeout';Continue;
      end;
      on E:Exception do begin ReasonCode:='archive-probe-failed';Continue;end;
    end;
    if (Status=401) or (Status=403) then begin ReasonCode:='archive-authorization-required';Exit;end;
    if not (Status in [200,206]) or not LooksLikeMedia(Data,Format) then Continue;
    FormatLock.Enter;
    try
      if FormatCache.Count>=256 then FormatCache.Clear;
      var Cache:=Default(TArchiveFormatCache);Cache.Format:=Format;Cache.Expires:=GetTickCount64+60*60*1000;
      FormatCache.AddOrSetValue(Key,Cache);
    finally FormatLock.Leave;end;
    URL:=Address;ReasonCode:='';Exit(True);
  end;
end;

initialization
  FormatLock:=TCriticalSection.Create;FormatCache:=TDictionary<string,TArchiveFormatCache>.Create;
finalization
  FormatCache.Free;FormatLock.Free;

end.
