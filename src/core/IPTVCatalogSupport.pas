unit IPTVCatalogSupport;

interface

uses System.SysUtils;

type
  TIPTVMediaCapabilities = record
    Radio: Boolean;
    ArchiveDays, ChannelNumber: Integer;
    AddedUTC: Int64;
    CatchupMode, CatchupTemplate: string;
  end;

function PlaylistAttribute(const Line, Name: string): string;
function PlaylistTitle(const Line: string): string;
function ResolveCatalogReference(const Base, Value: string): string;
function IsHTTPReference(const Value: string): Boolean;
function IsSameHTTPOrigin(const A, B: string): Boolean;
function ScopedPlaylistKey(const Source: string; NativeXtream: Boolean): string;
function ScopedItemKey(const Scope, Kind, ProviderID, StreamURL: string): string;
function ReadPlaylistCapabilities(const Line: string): TIPTVMediaCapabilities;
function PlaylistPlaybackOptions(const UserAgent, Referrer: string): TArray<string>;
function ValidAddedUTC(const Value: string): Int64;
function BoundedArchiveDays(const Value: string): Integer;

implementation

uses System.StrUtils, System.Hash, System.Net.URLClient, System.IOUtils,
  System.RegularExpressions, System.Classes, System.Math, System.Generics.Collections, System.DateUtils;

function PlaylistAttribute(const Line, Name: string): string;
var I, Start, Stop: Integer; Key, Value: string; Quote: Char;
begin
  Result := '';
  // Parse the attribute section only. Never match a suffix (http-user-agent
  // is not user-agent) or a string inside the display title.
  if StartsText('#EXTINF:',Line) then I := 9
  else if StartsText('#EXTM3U',Line) then I := 8
  else Exit;
  while I <= Length(Line) do
  begin
    while (I <= Length(Line)) and (Line[I] <= ' ') do Inc(I);
    if (I > Length(Line)) or (Line[I] = ',') then Break;
    Start := I;
    while (I <= Length(Line)) and not CharInSet(Line[I], ['=', ',', ' ', #9]) do Inc(I);
    Key := Copy(Line, Start, I-Start);
    while (I <= Length(Line)) and (Line[I] <= ' ') do Inc(I);
    if (I > Length(Line)) or (Line[I] = ',') then Break;
    if Line[I] <> '=' then Continue;
    Inc(I);
    while (I <= Length(Line)) and (Line[I] <= ' ') do Inc(I);
    if I > Length(Line) then Break;
    Quote := Line[I];
    if CharInSet(Quote, ['"', #39]) then
    begin
      Inc(I); Start := I;
      while (I <= Length(Line)) and (Line[I] <> Quote) do Inc(I);
      if I > Length(Line) then Exit;
      Stop := I; Inc(I);
    end
    else
    begin
      Start := I;
      while (I <= Length(Line)) and not CharInSet(Line[I], [',', ' ', #9]) do Inc(I);
      Stop := I;
    end;
    Value := Copy(Line, Start, Stop-Start);
    if SameText(Key, Name) then Exit(Value);
  end;
end;

function PlaylistTitle(const Line: string): string;
var I: Integer; Quote: Char;
begin
  Result := '';
  if not StartsText('#EXTINF:',Line) then Exit;
  I := Length('#EXTINF:')+1;
  while I<=Length(Line) do
  begin
    while (I<=Length(Line)) and (Line[I]<=' ') do Inc(I);
    if I>Length(Line) then Exit;
    if Line[I]=',' then Exit(Trim(Copy(Line,I+1,MaxInt)));
    // Quotes delimit an attribute only at the start of its value. An
    // apostrophe in an unquoted value (e.g. tvg-name=Bob's) is ordinary text.
    while (I<=Length(Line)) and not CharInSet(Line[I],['=',',',' ',#9]) do Inc(I);
    while (I<=Length(Line)) and (Line[I]<=' ') do Inc(I);
    if I>Length(Line) then Exit;
    if Line[I]=',' then Exit(Trim(Copy(Line,I+1,MaxInt)));
    if Line[I]<>'=' then Continue;
    Inc(I);
    while (I<=Length(Line)) and (Line[I]<=' ') do Inc(I);
    if I>Length(Line) then Exit;
    Quote := Line[I];
    if CharInSet(Quote,['"',#39]) then
    begin
      Inc(I);
      while (I<=Length(Line)) and (Line[I]<>Quote) do Inc(I);
      if I>Length(Line) then Exit;
      Inc(I);
    end
    else
      while (I<=Length(Line)) and not CharInSet(Line[I],[',',' ',#9]) do Inc(I);
  end;
end;

function IsHTTPReference(const Value: string): Boolean;
begin
  Result := False;
  if (Value = '') or (Length(Value) > 16384) or TRegEx.IsMatch(Value,'[\x00-\x20\\]') then Exit;
  try
    var U := TURI.Create(Value);
    Result := (SameText(U.Scheme,'http') or SameText(U.Scheme,'https')) and
      (U.Host <> '') and (U.Username = '') and (U.Password = '');
  except
    Result := False;
  end;
end;

function IsSameHTTPOrigin(const A, B: string): Boolean;
  function EffectivePort(const U: TURI): Integer;
  begin
    Result := U.Port;
    if Result<=0 then
      if SameText(U.Scheme,'https') then Result := 443 else Result := 80;
  end;
begin
  Result := False;
  if not IsHTTPReference(A) or not IsHTTPReference(B) then Exit;
  var X := TURI.Create(A); var Y := TURI.Create(B);
  Result := SameText(X.Scheme,Y.Scheme) and SameText(X.Host,Y.Host) and (EffectivePort(X)=EffectivePort(Y));
end;

function ResolveCatalogReference(const Base, Value: string): string;
var M: TMatch; Origin, Path, Tail: string; Parts: TList<string>;
begin
  Result := Trim(Value);
  if (Result='') or (Base='') then Exit;
  // An already absolute provider reference (including stalker-cmd) must not
  // be rebound. Relative HTTP references use only the declared playlist base.
  if TRegEx.IsMatch(Result,'^[A-Za-z][A-Za-z0-9+.-]*:') then Exit;
  if IsHTTPReference(Base) then
  begin
    M := TRegEx.Match(Base,'^(https?://[^/?#]+)([^?#]*)',[roIgnoreCase]);
    if not M.Success then Exit('');
    Origin := M.Groups[1].Value;
    if StartsStr('//',Result) then
    begin
      Result := Copy(Origin,1,Pos(':',Origin)) + Result;
      if not IsHTTPReference(Result) then Result := '';
      Exit;
    end;
    if StartsStr('?',Result) then Exit(Origin+M.Groups[2].Value+Result);
    if StartsStr('#',Result) then
    begin
      var FragmentAt := Pos('#',Base);
      if FragmentAt>0 then Exit(Copy(Base,1,FragmentAt-1)+Result);
      Exit(Base+Result);
    end;
    Path := Result; Tail := '';
    var Q := Pos('?',Path); var H := Pos('#',Path);
    if (H>0) and ((Q=0) or (H<Q)) then Q := H;
    if Q>0 then begin Tail := Copy(Path,Q,MaxInt); Delete(Path,Q,MaxInt); end;
    if not StartsStr('/',Path) then
    begin
      var Parent := M.Groups[2].Value;
      Path := Copy(Parent,1,LastDelimiter('/',Parent))+Path;
    end;
    Parts := TList<string>.Create;
    try
      for var P in Path.Split(['/']) do
        if (P='') or (P='.') then Continue
        else if P='..' then
        begin
          if Parts.Count>0 then Parts.Delete(Parts.Count-1);
        end
        else Parts.Add(P);
      Result := Origin+'/'+string.Join('/',Parts.ToArray);
      if EndsStr('/',Path) and not EndsStr('/',Result) then Result := Result+'/';
      Result := Result+Tail;
    finally Parts.Free; end;
    if not IsHTTPReference(Result) then Result := '';
  end
  else if TPath.IsPathRooted(Base) then
  begin
    if not TPath.IsPathRooted(Result) then
      Result := ExpandFileName(TPath.Combine(ExtractFileDir(Base),Result));
  end;
end;

function ScopedPlaylistKey(const Source: string; NativeXtream: Boolean): string;
var S: string;
begin
  S := Source;
  // Preserve the established keys for existing native Xtream collections.
  if NativeXtream then S := TRegEx.Replace(S,'([?&]password=)[^&]*','$1',[roIgnoreCase]);
  Result := THashSHA2.GetHashString(S);
end;

function ScopedItemKey(const Scope, Kind, ProviderID, StreamURL: string): string;
var Identity: string;
begin
  Identity := ProviderID;
  if Identity='' then Identity := StreamURL;
  if (Scope='') or (Identity='') then Exit('');
  Result := THashSHA2.GetHashString(Scope+#0+Kind+#0+Identity);
end;

function ValidAddedUTC(const Value: string): Int64;
begin
  Result := StrToInt64Def(Value,0);
  // Portals write the day out: 2024-05-31 18:20:00.
  if (Result=0) and (Length(Value)>=10) and (Value[5]='-') and (Value[8]='-') then
  begin
    var Day: TDateTime;
    if TryEncodeDateTime(StrToIntDef(Copy(Value,1,4),0),StrToIntDef(Copy(Value,6,2),0),StrToIntDef(Copy(Value,9,2),0),
      EnsureRange(StrToIntDef(Copy(Value,12,2),0),0,23),EnsureRange(StrToIntDef(Copy(Value,15,2),0),0,59),0,0,Day) and
      (Day>25569) then Result := DateTimeToUnix(Day,True);
  end;
  if (Result<0) or (Result>253402300799) or
    (Result>DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True)+86400) then Result := 0;
end;

function BoundedArchiveDays(const Value: string): Integer;
begin
  Result := EnsureRange(StrToIntDef(Value,0),0,365);
end;

function PlaylistPlaybackOptions(const UserAgent, Referrer: string): TArray<string>;
var Agent, RefererURL: string;
begin
  Result := nil;
  Agent := Trim(UserAgent); RefererURL := Trim(Referrer);
  if (Agent<>'') and (Length(Agent)<=2048) and
     not TRegEx.IsMatch(UserAgent,'[\x00-\x1F\x7F]') then
    Result := Result+[':http-user-agent='+Agent];
  if (Length(RefererURL)<=2048) and IsHTTPReference(RefererURL) and
     not TRegEx.IsMatch(Referrer,'[\x00-\x1F\x7F]') then
    Result := Result+[':http-referrer='+RefererURL];
end;

function ReadPlaylistCapabilities(const Line: string): TIPTVMediaCapabilities;
var S: string;
begin
  Result := Default(TIPTVMediaCapabilities);
  S := PlaylistAttribute(Line,'radio');
  Result.Radio := SameText(S,'true') or (S='1');
  Result.ChannelNumber := Max(0,StrToIntDef(PlaylistAttribute(Line,'tvg-chno'),0));
  if Result.ChannelNumber=0 then Result.ChannelNumber := Max(0,StrToIntDef(PlaylistAttribute(Line,'channel-number'),0));
  Result.ArchiveDays := BoundedArchiveDays(PlaylistAttribute(Line,'catchup-days'));
  if Result.ArchiveDays=0 then Result.ArchiveDays := BoundedArchiveDays(PlaylistAttribute(Line,'timeshift'));
  if Result.ArchiveDays=0 then Result.ArchiveDays := BoundedArchiveDays(PlaylistAttribute(Line,'tvg-rec'));
  Result.CatchupMode := LowerCase(Trim(PlaylistAttribute(Line,'catchup')));
  Result.CatchupTemplate := PlaylistAttribute(Line,'catchup-source');
  Result.AddedUTC := ValidAddedUTC(PlaylistAttribute(Line,'added-utc'));
  if Result.AddedUTC=0 then Result.AddedUTC := ValidAddedUTC(PlaylistAttribute(Line,'added'));
  if Result.AddedUTC=0 then Result.AddedUTC := ValidAddedUTC(PlaylistAttribute(Line,'last-modified'));
end;

end.
