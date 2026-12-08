unit IPTVMetadata;

interface

uses System.SysUtils, System.JSON;

type
  TMetadataKind = (mkMovie, mkSeries);
  TMetadataQuery = record
    Kind: TMetadataKind;
    Title, Language, IMDbID: string;
    Year, TMDBID: Integer;
  end;
  TMetadataReference = record
    ID: Integer;
    Title, ImagePath: string;
  end;
  TMetadataSnapshot = record
    ID, Year, Runtime: Integer;
    Title, Overview, PosterPath, BackdropPath, Genres, Cast, Crew, Directors: string;
    OriginalLanguage: string;
    Similar: TArray<TMetadataReference>;
    TrailerKey: string;
    HasRating: Boolean;
    Rating: Double;
  end;

type
  TMetadataExtra = (meEpisode, meActor, meTrending, meImageConfiguration);
  TMetadataExtraQuery = record
    Extra: TMetadataExtra;
    Kind: TMetadataKind;
    ID, Season, Episode: Integer;
    Language: string;
  end;
  TMetadataExtraSnapshot = record
    Name, Description, ImagePath, SecureImageBase: string;
    ID, Season, Episode: Integer;
    Items: TArray<TMetadataReference>;
    PosterSizes, BackdropSizes: TArray<string>;
  end;

function ResolveMetadataExtra(const Query: TMetadataExtraQuery; const AccessToken: string;
  out Snapshot: TMetadataExtraSnapshot): Boolean;
function ParseMetadataExtra(const Query: TMetadataExtraQuery; Root: TJSONObject;
  out Snapshot: TMetadataExtraSnapshot): Boolean;
function MatchMetadata(const Query: TMetadataQuery; Rows: TJSONArray;
  ByExternalID: Boolean = False): Integer;
function ParseMetadata(const Kind: TMetadataKind; ExpectedID: Integer;
  Root: TJSONObject; out Snapshot: TMetadataSnapshot): Boolean;
function ResolveMetadata(const Query: TMetadataQuery; const AccessToken: string;
  out Snapshot: TMetadataSnapshot): Boolean;
function MetadataQueryFromFileName(const FileName, Language: string): TMetadataQuery;

implementation

uses System.Net.HttpClient, System.Net.URLClient, System.NetEncoding,
  System.Classes, System.RegularExpressions, System.Hash, System.SyncObjs, System.Generics.Collections,
  Winapi.Windows, MediaIdentity;

const
  KindPath: array[TMetadataKind] of string = ('movie', 'tv');
  NameField: array[TMetadataKind] of string = ('title', 'name');
  DateField: array[TMetadataKind] of string = ('release_date', 'first_air_date');
  MaximumMetadataCacheEntries = 128;

function MetadataQueryFromFileName(const FileName, Language: string): TMetadataQuery;
begin
  Result := Default(TMetadataQuery);
  Result.Language := Copy(Language, 1, 32);
  if (FileName = '') or FileName.Contains('://') then Exit;
  var Name := ParseMediaName(FileName);
  if Name.IsEpisode then Result.Kind := mkSeries else Result.Kind := mkMovie;
  Result.Title := Name.Title; Result.Year := Name.Year;
  // This is a search suggestion, not an identity. IDs remain unset; the existing
  // resolver requires one unique exact title/year match or an explicit ID.
end;

function MetadataImagePath(const Value: string): string;
begin
  if (Length(Value) <= 513) and TRegEx.IsMatch(Value, '^/[a-zA-Z0-9_.-]+$') then Result := Value
  else Result := '';
end;

function MatchMetadata(const Query: TMetadataQuery; Rows: TJSONArray;
  ByExternalID: Boolean): Integer;
begin
  Result := 0;
  if Rows = nil then Exit;
  var Name := Trim(Query.Title);
  if not ByExternalID and ((Name = '') or (Query.Year <= 0)) then Exit;
  for var Row in Rows do
  begin
    if not (Row is TJSONObject) then Continue;
    if not SameText(Row.GetValue<string>('media_type', KindPath[Query.Kind]), KindPath[Query.Kind]) then Continue;
    var ID := Row.GetValue<Integer>('id', 0);
    if ID <= 0 then Continue;
    if not ByExternalID then
    begin
      var Year := StrToIntDef(Copy(Row.GetValue<string>(DateField[Query.Kind], ''), 1, 4), 0);
      if Year <> Query.Year then Continue;
      if not SameText(Name, Trim(Row.GetValue<string>(NameField[Query.Kind], ''))) and
         not SameText(Name, Trim(Row.GetValue<string>('original_' + NameField[Query.Kind], ''))) then Continue;
    end;
    if (Result <> 0) and (ID <> Result) then Exit(0);
    Result := ID;
  end;
end;

function JoinNames(Value: TJSONValue; const Job: string = ''): string;
begin
  Result := '';
  if not (Value is TJSONArray) then Exit;
  var Names := TStringList.Create;
  try
    for var Row in TJSONArray(Value) do
    begin
      if (Job <> '') and not SameText(Job, Row.GetValue<string>('job','')) then Continue;
      var Name := Copy(Row.GetValue<string>('name', ''), 1, 256);
      if (Name = '') or (Names.IndexOf(Name) >= 0) then Continue;
      Names.Add(Name);
      if Result <> '' then Result := Result + ', ';
      Result := Result + Name;
      if Names.Count = 32 then Break;
    end;
  finally
    Names.Free;
  end;
end;

function ReadReferences(Value: TJSONValue; Kind: TMetadataKind): TArray<TMetadataReference>;
begin
  Result := nil;
  if not (Value is TJSONArray) then Exit;
  var Rows := TList<TMetadataReference>.Create;
  try
    for var Row in TJSONArray(Value) do
    begin
      if not (Row is TJSONObject) then Continue;
      var Ref := Default(TMetadataReference);
      Ref.ID := Row.GetValue<Integer>('id', 0);
      Ref.Title := Copy(Row.GetValue<string>(NameField[Kind], ''), 1, 512);
      Ref.ImagePath := MetadataImagePath(Row.GetValue<string>('poster_path', ''));
      if (Ref.ID <= 0) or (Ref.Title = '') then Continue;
      Rows.Add(Ref);
      if Rows.Count >= 40 then Break;
    end;
    Result := Rows.ToArray;
  finally
    Rows.Free;
  end;
end;

function ParseMetadata(const Kind: TMetadataKind; ExpectedID: Integer;
  Root: TJSONObject; out Snapshot: TMetadataSnapshot): Boolean;
begin
  Snapshot := Default(TMetadataSnapshot);
  Result := (ExpectedID > 0) and Assigned(Root) and
    (Root.GetValue<Integer>('id', 0) = ExpectedID);
  if not Result then Exit;
  Snapshot.ID := ExpectedID;
  Snapshot.Title := Copy(Root.GetValue<string>(NameField[Kind], ''), 1, 512);
  Snapshot.Year := StrToIntDef(Copy(Root.GetValue<string>(DateField[Kind], ''),1,4),0);
  Snapshot.Overview := Copy(Root.GetValue<string>('overview', ''), 1, 16384);
  Snapshot.Runtime := Root.GetValue<Integer>('runtime', 0);
  Snapshot.PosterPath := MetadataImagePath(Root.GetValue<string>('poster_path', ''));
  Snapshot.BackdropPath := MetadataImagePath(Root.GetValue<string>('backdrop_path', ''));
  Snapshot.OriginalLanguage := Copy(Root.GetValue<string>('original_language', ''), 1, 16);
  if Kind = mkSeries then
  begin
    var Runtimes := Root.FindValue('episode_run_time');
    if (Runtimes is TJSONArray) and (TJSONArray(Runtimes).Count > 0) then
      Snapshot.Runtime := StrToIntDef(TJSONArray(Runtimes).Items[0].Value, 0);
  end;
  Snapshot.Genres := JoinNames(Root.FindValue('genres'));
  Snapshot.Cast := JoinNames(Root.FindValue('credits.cast'));
  Snapshot.Crew := JoinNames(Root.FindValue('credits.crew'));
  Snapshot.Directors := JoinNames(Root.FindValue('credits.crew'), 'Director');
  Snapshot.Similar := ReadReferences(Root.FindValue('similar.results'), Kind);
  var Videos := Root.FindValue('videos.results');
  if Videos is TJSONArray then
    for var Video in TJSONArray(Videos) do
      if SameText(Video.GetValue<string>('type',''), 'Trailer') and
         SameText(Video.GetValue<string>('site',''), 'YouTube') and
         TRegEx.IsMatch(Video.GetValue<string>('key',''), '^[a-zA-Z0-9_-]{11}$') then
      begin
        Snapshot.TrailerKey := Video.GetValue<string>('key','');
        Break;
      end;
  Snapshot.HasRating := (Root.GetValue<Integer>('vote_count', 0) > 0) and
    Root.TryGetValue<Double>('vote_average', Snapshot.Rating) and
    (Snapshot.Rating >= 0) and (Snapshot.Rating <= 10);
end;

type
  TMetadataStream = class(TMemoryStream)
  private
    FDeadline: UInt64;
  public
    constructor Create;
    function Write(const Buffer; Count: Longint): Longint; override;
    procedure SetSize(const NewSize: Int64); override;
  end;

constructor TMetadataStream.Create;
begin inherited Create; FDeadline := GetTickCount64 + 15000; end;

procedure TMetadataStream.SetSize(const NewSize: Int64);
begin
  if (NewSize < 0) or (NewSize > 2 * 1024 * 1024) then
    raise EStreamError.Create('Metadata response exceeds limit');
  inherited SetSize(NewSize);
end;

function TMetadataStream.Write(const Buffer; Count: Longint): Longint;
begin
  if GetTickCount64 >= FDeadline then raise EAbort.Create('Metadata response timed out');
  if (Count < 0) or (Position > 2*1024*1024 - Count) then
    raise EStreamError.Create('Metadata response exceeds limit');
  Result := inherited Write(Buffer, Count);
end;

type
  TMetadataExtraCacheEntry = record
    Snapshot:TMetadataExtraSnapshot;
    Expires:UInt64;
  end;
  TMetadataCacheEntry = record
    Snapshot: TMetadataSnapshot;
    Expires: UInt64;
    Found: Boolean;
  end;

var
  CacheLock: TCriticalSection;
  Cache: TDictionary<string, TMetadataCacheEntry>;
  ExtraCache:TDictionary<string,TMetadataExtraCacheEntry>;
  WorkLocks: array[0..3] of TCriticalSection;
  RetryAt: UInt64;

function GetObject(Client: THTTPClient; const AccessToken, Path: string; var Cacheable: Boolean): TJSONObject;
begin
  Result := nil;
  var Data := TMetadataStream.Create;
  try
    var Reply := Client.Get('https://api.themoviedb.org/3/' + Path, Data,
      [TNetHeader.Create('Authorization', 'Bearer ' + AccessToken)]);
    if Reply.StatusCode = 429 then
    begin
      var Seconds := StrToIntDef(Reply.HeaderValue['Retry-After'], 60);
      if Seconds < 1 then Seconds := 1;
      if Seconds > 3600 then Seconds := 3600;
      CacheLock.Enter;
      try
        var Deadline := GetTickCount64 + UInt64(Seconds) * 1000;
        if Deadline > RetryAt then RetryAt := Deadline;
      finally
        CacheLock.Leave;
      end;
    end;
    if Reply.StatusCode = 404 then Cacheable := True;
    if Reply.StatusCode <> 200 then Exit;
    var Bytes: UTF8String;
    SetString(Bytes, PAnsiChar(Data.Memory), Data.Size);
    var Value := TJSONObject.ParseJSONValue(UTF8ToString(Bytes));
    if Value is TJSONObject then Result := TJSONObject(Value) else Value.Free;
  finally
    Data.Free;
  end;
end;

function FetchMetadata(const Query: TMetadataQuery; const AccessToken: string;
  out Snapshot: TMetadataSnapshot; out Cacheable: Boolean): Boolean;
var
  Client: THTTPClient;

begin
  Result := False;
  Snapshot := Default(TMetadataSnapshot);
  if (AccessToken = '') or AccessToken.Contains(#13) or AccessToken.Contains(#10) then Exit;
  Cacheable := False;
  Client := THTTPClient.Create;
  try
    try
      Client.HandleRedirects := False;
      Client.ConnectionTimeout := 3500;
      Client.ResponseTimeout := 5000;
      var Locale := TNetEncoding.URL.Encode(Query.Language);
      var ID := Query.TMDBID;
      if ID <= 0 then
      begin
        var External := TRegEx.IsMatch(Query.IMDbID, '^tt[0-9]{7,12}$');
        var Path: string;
        var Key := 'results';
        if External then
        begin
          Path := 'find/' + Query.IMDbID + '?external_source=imdb_id';
          Key := KindPath[Query.Kind] + '_results';
        end
        else
        begin
          if (Trim(Query.Title) = '') or (Query.Year <= 0) then Exit;
          Path := 'search/' + KindPath[Query.Kind] + '?query=' + TNetEncoding.URL.Encode(Query.Title) +
            '&language=' + Locale;
          if Query.Kind = mkMovie then Path := Path + '&primary_release_year='
          else Path := Path + '&first_air_date_year=';
          Path := Path + IntToStr(Query.Year);
        end;
        var Search := GetObject(Client, AccessToken, Path, Cacheable);
        try
          if (Search = nil) or (Search.GetValue<Integer>('total_pages', 1) > 1) then Exit;
          var Rows := Search.GetValue(Key);
          if Rows is TJSONArray then
          begin
            ID := MatchMetadata(Query, TJSONArray(Rows), External);
            Cacheable := ID = 0;
          end;
        finally
          Search.Free;
        end;
      end;
      if ID <= 0 then Exit;
      var Details := GetObject(Client, AccessToken, KindPath[Query.Kind] + '/' + IntToStr(ID) + '?language=' + Locale + '&append_to_response=credits,videos,similar', Cacheable);
      try
        Result := ParseMetadata(Query.Kind, ID, Details, Snapshot);
        Cacheable := Result or Cacheable;
      finally
        Details.Free;
      end;
    except
      Result := False;
    end;
  finally
    Client.Free;
  end;
end;

function ResolveMetadata(const Query: TMetadataQuery; const AccessToken: string;
  out Snapshot: TMetadataSnapshot): Boolean;
begin
  Snapshot := Default(TMetadataSnapshot);
  if (AccessToken = '') or (Length(AccessToken) > 8192) or AccessToken.Contains(#13) or AccessToken.Contains(#10) or
    (Length(Query.Title) > 1024) or (Length(Query.Language) > 32) or
    (Query.Year < 0) or (Query.Year > 3000) then Exit(False);
  var Key := THashSHA2.GetHashString(AccessToken + #0 + KindPath[Query.Kind] + #0 +
    IntToStr(Query.TMDBID) + #0 + Query.IMDbID + #0 + Query.Title + #0 +
    IntToStr(Query.Year) + #0 + Query.Language);
  var Lock := WorkLocks[StrToInt('$' + Copy(Key,1,2)) mod Length(WorkLocks)];
  Lock.Enter;
  try
    var Entry := Default(TMetadataCacheEntry);
    CacheLock.Enter;
    try
      if Cache.TryGetValue(Key, Entry) and (Entry.Expires > GetTickCount64) then
      begin
        Snapshot := Entry.Snapshot;
        Exit(Entry.Found);
      end;
      if GetTickCount64 < RetryAt then Exit(False);
    finally
      CacheLock.Leave;
    end;
    var Cacheable := False;
    Result := FetchMetadata(Query, AccessToken, Snapshot, Cacheable);
    if not Cacheable then Exit;
    Entry.Snapshot := Snapshot;
    Entry.Found := Result;
    if Result then Entry.Expires := GetTickCount64 + 86400000
    else Entry.Expires := GetTickCount64 + 300000;
    CacheLock.Enter;
    try
      if Cache.Count >= MaximumMetadataCacheEntries then
      begin
        var Victim := '';
        var Earliest := High(UInt64);
        for var Pair in Cache do
          if Pair.Value.Expires < Earliest then
          begin
            Earliest := Pair.Value.Expires;
            Victim := Pair.Key;
          end;
        Cache.Remove(Victim);
      end;
      Cache.AddOrSetValue(Key, Entry);
    finally
      CacheLock.Leave;
    end;
  finally
    Lock.Leave;
  end;
end;

function ParseMetadataExtra(const Query: TMetadataExtraQuery; Root: TJSONObject;
  out Snapshot: TMetadataExtraSnapshot): Boolean;
  function Sizes(const Field: string): TArray<string>;
  begin
    Result := nil;
    var Values := Root.FindValue('images.' + Field);
    if Values is TJSONArray then
      for var Size in TJSONArray(Values) do
      begin
        if (Length(Size.Value) <= 8) and TRegEx.IsMatch(Size.Value,'^(original|w[0-9]{1,5})$') then Result := Result + [Size.Value];
        if Length(Result) >= 32 then Break;
      end;
  end;
begin
  Snapshot := Default(TMetadataExtraSnapshot);
  if Root = nil then Exit(False);
  case Query.Extra of
    meEpisode:
      begin
        Snapshot.ID := Root.GetValue<Integer>('id',0);
        Snapshot.Season := Root.GetValue<Integer>('season_number',-1);
        Snapshot.Episode := Root.GetValue<Integer>('episode_number',-1);
        if (Snapshot.ID <= 0) or (Snapshot.Season <> Query.Season) or
           (Snapshot.Episode <> Query.Episode) or
           (Root.GetValue<Integer>('show_id',Query.ID) <> Query.ID) then Exit(False);
        Snapshot.Name := Copy(Root.GetValue<string>('name',''), 1, 512);
        Snapshot.Description := Copy(Root.GetValue<string>('overview',''), 1, 16384);
        Snapshot.ImagePath := MetadataImagePath(Root.GetValue<string>('still_path',''));
      end;
    meActor:
      begin
        Snapshot.ID := Root.GetValue<Integer>('id',0);
        if (Query.ID <= 0) or (Snapshot.ID <> Query.ID) then Exit(False);
        Snapshot.Name := Copy(Root.GetValue<string>('name',''), 1, 512);
        Snapshot.Description := Copy(Root.GetValue<string>('biography',''), 1, 16384);
        Snapshot.ImagePath := MetadataImagePath(Root.GetValue<string>('profile_path',''));
        Snapshot.Items := ReadReferences(Root.FindValue('combined_credits.cast'),Query.Kind);
      end;
    meTrending:
      begin
        if not (Root.GetValue('results') is TJSONArray) then Exit(False);
        Snapshot.Items := ReadReferences(Root.GetValue('results'),Query.Kind);
      end;
    meImageConfiguration:
      begin
        Snapshot.SecureImageBase := Root.GetValue<string>('images.secure_base_url','');
        if (Length(Snapshot.SecureImageBase) > 256) or
          not Snapshot.SecureImageBase.StartsWith('https://image.tmdb.org/') then Exit(False);
        Snapshot.PosterSizes := Sizes('poster_sizes');
        Snapshot.BackdropSizes := Sizes('backdrop_sizes');
      end;
  end;
  Result := True;
end;

function ResolveMetadataExtra(const Query: TMetadataExtraQuery; const AccessToken: string;
  out Snapshot: TMetadataExtraSnapshot): Boolean;
begin
  Result := False;
  Snapshot := Default(TMetadataExtraSnapshot);
  if (AccessToken = '') or (Length(AccessToken) > 8192) or AccessToken.Contains(#10) or AccessToken.Contains(#13) or
    (Length(Query.Language) > 32) then Exit;
  var Path: string;
  case Query.Extra of
    meEpisode:
      begin
        if (Query.ID <= 0) or (Query.Season < 0) or (Query.Episode <= 0) then Exit;
        Path := Format('tv/%d/season/%d/episode/%d',[Query.ID,Query.Season,Query.Episode]);
      end;
    meActor:
      begin
        if Query.ID <= 0 then Exit;
        Path := 'person/' + IntToStr(Query.ID);
      end;
    meTrending: Path := 'trending/' + KindPath[Query.Kind] + '/day';
    meImageConfiguration: Path := 'configuration';
  end;
  var Key := THashSHA2.GetHashString(AccessToken+#0+Path+#0+Query.Language+#0+IntToStr(Ord(Query.Kind)));
  var Lock := WorkLocks[Ord(Query.Extra)];
  Lock.Enter;
  try
    var Entry := Default(TMetadataExtraCacheEntry);
    CacheLock.Enter;
    try
      if ExtraCache.TryGetValue(Key,Entry) and (Entry.Expires>GetTickCount64) then
      begin Snapshot := Entry.Snapshot; Exit(True); end;
      if GetTickCount64 < RetryAt then Exit;
    finally
      CacheLock.Leave;
    end;
    var HTTP := THTTPClient.Create;
    try
      try
        HTTP.HandleRedirects := False;
        HTTP.ConnectionTimeout := 3500;
        HTTP.ResponseTimeout := 5000;
        var Cacheable := False;
        var Endpoint := Path+'?language='+TNetEncoding.URL.Encode(Query.Language);
        if Query.Extra=meActor then Endpoint := Endpoint+'&append_to_response=combined_credits';
        var Root := GetObject(HTTP,AccessToken,Endpoint,Cacheable);
        try
          Result := ParseMetadataExtra(Query,Root,Snapshot);
          if Result then
          begin
            Entry.Snapshot := Snapshot;
            case Query.Extra of
              meTrending: Entry.Expires := GetTickCount64+15*60*1000;
              meImageConfiguration: Entry.Expires := GetTickCount64+7*UInt64(24*60*60*1000);
              else Entry.Expires := GetTickCount64+24*60*60*1000;
            end;
            CacheLock.Enter;
            try
              if ExtraCache.Count >= MaximumMetadataCacheEntries then
              begin
                var Victim := ''; var Earliest := High(UInt64);
                for var Pair in ExtraCache do
                  if Pair.Value.Expires<Earliest then
                  begin Earliest := Pair.Value.Expires; Victim := Pair.Key; end;
                ExtraCache.Remove(Victim);
              end;
              ExtraCache.AddOrSetValue(Key,Entry);
            finally CacheLock.Leave; end;
          end;
        finally
          Root.Free;
        end;
      except
        Result := False;
      end;
    finally
      HTTP.Free;
    end;
  finally
    Lock.Leave;
  end;
end;

initialization
  CacheLock := TCriticalSection.Create;
  Cache := TDictionary<string,TMetadataCacheEntry>.Create;
  ExtraCache := TDictionary<string,TMetadataExtraCacheEntry>.Create;
  for var I := Low(WorkLocks) to High(WorkLocks) do WorkLocks[I] := TCriticalSection.Create;
finalization
  for var I := Low(WorkLocks) to High(WorkLocks) do WorkLocks[I].Free;
  ExtraCache.Free;
  Cache.Free;
  CacheLock.Free;
end.
