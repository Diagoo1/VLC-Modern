unit OpenSubtitlesDownloader;

interface

uses
  System.SysUtils, System.Classes, System.IOUtils, System.Math, System.JSON, System.ZLib,
  System.NetEncoding, System.Net.HttpClient, System.Net.URLClient;

type
  TSubDownloadComplete = reference to procedure(const SubPath: string; Success: Boolean; const ErrorMsg: string);

  TSubtitleTranslationProvider = (stpGoogleCloud, stpLegacyGoogle);
  TSubtitleTranslationOptions = record
    Provider: TSubtitleTranslationProvider;
    Consent: Boolean;
  end;

  TSubtitleCandidate = record
    FileID, DownloadCount, MatchScore, Year, Season, Episode: Integer;
    Language, ReleaseName, FeatureTitle: string;
    FPS: Double;
    HashMatched, IdentityMatched, Trusted, HearingImpaired, MachineTranslated: Boolean;
  end;
  TSubtitleSearchComplete = reference to procedure(
    const Matches: TArray<TSubtitleCandidate>; const ErrorMsg: string);

  TOpenSubtitlesDownloader = class
  public
    class procedure CancelPending; static;
    class function Shutdown(TimeoutMS: Cardinal = 1500): Boolean; static;
    class function ComputeMovieHash(const AFilePath: string; out AHash: string; out ASize: Int64): Boolean;
    class procedure DownloadSubtitleAsync(
      const AVideoFilePath: string;
      const ALanguages: string = 'ar,en';
      OnComplete: TSubDownloadComplete = nil
    );
    class function ParseTranslationResponse(const JSONText: string): string; static;
    class function ParseCloudTranslationResponse(const JSONText: string; ExpectedCount: Integer): TArray<string>; static;
    class procedure TranslateSRTWithOptionsAsync(const AInputSRTPath, ATargetLang: string;
      const Options: TSubtitleTranslationOptions; OnComplete: TSubDownloadComplete);
    class function EpisodeSearchParameters(const FileName: string): string; static;
    class procedure SearchAsync(const FileName: string; OnComplete: TSubtitleSearchComplete); overload;
    class procedure SearchAsync(const FileName, Languages: string; OnComplete: TSubtitleSearchComplete); overload;
    class procedure RankCandidates(var Matches: TArray<TSubtitleCandidate>;
      const FileName, Languages: string; VideoFPS: Double = 0); static;
    class procedure ClearCache; static;
    class procedure DownloadCandidateAsync(FileID: Integer; OnComplete: TSubDownloadComplete);
    class procedure TranslateSRTAsync(
      const AInputSRTPath: string;
      const ATargetLang: string = 'ar';
      OnComplete: TSubDownloadComplete = nil
    );
  end;

implementation

uses Winapi.Windows, System.SyncObjs, System.RegularExpressions,
  System.Generics.Collections, System.Generics.Defaults, System.StrUtils, System.Hash,
  HTTPReceiveAdapter, SubtitleTextIO, MediaServiceSettings, MediaIdentity;

const
  MaximumSubtitleWorkers = 2;
  MaximumSearchCacheEntries = 8;
  MaximumTextCacheEntries = 4;
  MaximumTextCacheBytes = 4 * 1024 * 1024;

type
  ISubtitleOperation = interface
    ['{99F4EAAD-E717-4CEC-A845-718FD7795262}']
    function Cancelled: Boolean;
    procedure Check;
    function Configure(HTTP: THTTPClient; MaximumBytes: Int64): THTTPReceiveAdapter;
    procedure Post(const Callback: TProc; const CancelCleanup: TProc = nil);
  end;
  TSubtitleWork = reference to procedure(const Job: ISubtitleOperation);
  TSubtitleOperation = class(TInterfacedObject, ISubtitleOperation)
  private
    FGeneration, FFinished: Integer;
    FDeadline: UInt64;
  public
    constructor Create(TimeoutMS: Cardinal);
    procedure Finish;
    function Cancelled: Boolean;
    procedure Check;
    function Configure(HTTP: THTTPClient; MaximumBytes: Int64): THTTPReceiveAdapter;
    procedure Post(const Callback: TProc; const CancelCleanup: TProc = nil);
  end;
  TSubtitleBuffer = class(TMemoryStream)
  private
    FMaximum: Int64;
  public
    constructor Create(Maximum: Int64);
    function Write(const Buffer; Count: Longint): Longint; override;
    procedure SetSize(const NewSize: Int64); override;
    function Text: string;
  end;
  ISubtitlePostCleanup = interface
    ['{3EE483B0-C709-49E7-B28B-F190A88E6B8A}']
    procedure Accept;
  end;
  TSubtitlePostCleanup = class(TInterfacedObject, ISubtitlePostCleanup)
  private
    FCleanup: TProc;
  public
    constructor Create(const Cleanup: TProc);
    destructor Destroy; override;
    procedure Accept;
  end;
  TSubtitleSearchCache = record
    Key: string;
    ExpiresMS, UsedMS: UInt64;
    Matches: TArray<TSubtitleCandidate>;
  end;
  TSubtitleTextCache = record
    FileID: Integer;
    ExpiresMS, UsedMS: UInt64;
    Text: string;
  end;

var
  SubtitleLock: TCriticalSection;
  SubtitleIdle: TEvent;
  SubtitleWorkers, SubtitleGeneration, SubtitleClosing: Integer;
  SearchCache: TList<TSubtitleSearchCache>;
  TextCache: TList<TSubtitleTextCache>;

constructor TSubtitlePostCleanup.Create(const Cleanup: TProc);
begin inherited Create; FCleanup := Cleanup; end;
destructor TSubtitlePostCleanup.Destroy;
begin
  try if Assigned(FCleanup) then FCleanup(); except end;
  inherited;
end;
procedure TSubtitlePostCleanup.Accept;
begin FCleanup := nil; end;

constructor TSubtitleBuffer.Create(Maximum: Int64);
begin inherited Create; FMaximum := Maximum; end;

function TSubtitleBuffer.Write(const Buffer; Count: Longint): Longint;
begin
  if (Count < 0) or (Position > FMaximum - Count) then
    raise EStreamError.Create('Subtitle response exceeds its size limit');
  Result := inherited Write(Buffer, Count);
end;

procedure TSubtitleBuffer.SetSize(const NewSize: Int64);
begin
  if (NewSize<0) or (NewSize>FMaximum) then raise EStreamError.Create('Subtitle response exceeds its size limit');
  inherited SetSize(NewSize);
end;

function TSubtitleBuffer.Text: string;
begin
  var Bytes: TBytes;
  SetLength(Bytes, Integer(Size));
  if Size > 0 then Move(Memory^, Bytes[0], Integer(Size));
  Result := TEncoding.UTF8.GetString(Bytes);
end;

constructor TSubtitleOperation.Create(TimeoutMS: Cardinal);
begin
  inherited Create;
  FGeneration := InterlockedCompareExchange(SubtitleGeneration, 0, 0);
  FDeadline := GetTickCount64 + TimeoutMS;
end;

function TSubtitleOperation.Cancelled: Boolean;
begin
  Result := (InterlockedCompareExchange(SubtitleClosing, 0, 0) <> 0) or
    (FGeneration <> InterlockedCompareExchange(SubtitleGeneration, 0, 0));
end;

procedure TSubtitleOperation.Check;
begin
  if Cancelled then raise EAbort.Create('Subtitle operation cancelled');
  if GetTickCount64 >= FDeadline then raise Exception.Create('Subtitle operation timed out');
end;

function TSubtitleOperation.Configure(HTTP: THTTPClient; MaximumBytes: Int64): THTTPReceiveAdapter;
begin
  HTTP.ConnectionTimeout := 4000; HTTP.ResponseTimeout := 6000;
  HTTP.SecureProtocols := [THTTPSecureProtocol.TLS12];
  HTTP.HandleRedirects := False;
  var Lifetime: ISubtitleOperation := Self;
  Result := THTTPReceiveAdapter.Create(procedure(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean)
    begin
      Abort := Abort or Lifetime.Cancelled or (ContentLength > MaximumBytes) or (ReadCount > MaximumBytes);
      if not Abort then
        try Lifetime.Check; except Abort := True; end;
    end);
  HTTP.OnReceiveData := Result.Receive;
end;

procedure TSubtitleOperation.Post(const Callback: TProc; const CancelCleanup: TProc);
begin
  var Lifetime: ISubtitleOperation := Self;
  var Cleanup: ISubtitlePostCleanup := TSubtitlePostCleanup.Create(CancelCleanup);
  TThread.ForceQueue(nil, procedure
    begin
      if not Lifetime.Cancelled and Assigned(Callback) then
      begin
        Callback(); Cleanup.Accept;
      end;
      // Dropping an undelivered/cancelled queue closure also frees its file.
    end);
end;

procedure TSubtitleOperation.Finish;
begin
  if InterlockedExchange(FFinished, 1) <> 0 then Exit;
  SubtitleLock.Enter;
  try
    Dec(SubtitleWorkers);
    if SubtitleWorkers = 0 then SubtitleIdle.SetEvent;
  finally SubtitleLock.Leave; end;
end;

function StartSubtitleWork(const Work: TSubtitleWork; TimeoutMS: Cardinal): Boolean;
begin
  Result := False;
  SubtitleLock.Enter;
  try
    if (SubtitleClosing <> 0) or (SubtitleWorkers >= MaximumSubtitleWorkers) then Exit;
    Inc(SubtitleWorkers); SubtitleIdle.ResetEvent;
  finally SubtitleLock.Leave; end;
  var Owner: TSubtitleOperation := nil;
  var Worker: TThread := nil;
  var Job: ISubtitleOperation;
  try
    Owner := TSubtitleOperation.Create(TimeoutMS);
    Job := Owner;
    Worker := TThread.CreateAnonymousThread(procedure
      begin
        try
          try Work(Job); except on E: EAbort do ; end;
        finally Owner.Finish; end;
      end);
    Worker.Start;
    Result := True;
  except
    if Worker <> nil then Worker.Free;
    if Owner <> nil then Owner.Finish
    else
    begin
      SubtitleLock.Enter;
      try Dec(SubtitleWorkers); if SubtitleWorkers=0 then SubtitleIdle.SetEvent;
      finally SubtitleLock.Leave; end;
    end;
  end;
end;

class procedure TOpenSubtitlesDownloader.CancelPending;
begin InterlockedIncrement(SubtitleGeneration); end;

class function TOpenSubtitlesDownloader.Shutdown(TimeoutMS: Cardinal): Boolean;
begin
  InterlockedExchange(SubtitleClosing, 1);
  CancelPending;
  Result := SubtitleIdle.WaitFor(TimeoutMS) = wrSignaled;
  if Result then
  begin
    // Finish signals while holding the accounting lock. Cross that lock before
    // finalization may free it; an awakened owner must not race Finish.Leave.
    SubtitleLock.Enter;
    try Result := SubtitleWorkers = 0;
    finally SubtitleLock.Leave; end;
  end;
end;


{$IFOPT Q+}{$DEFINE RESTORE_SUBTITLE_OVERFLOW}{$ENDIF}
{$Q-} // OpenSubtitles uses an unsigned sum modulo 2^64.
class function TOpenSubtitlesDownloader.ComputeMovieHash(
  const AFilePath: string;
  out AHash: string;
  out ASize: Int64
): Boolean;
var
  Stream: TFileStream;
  Buffer: array[0..8191] of UInt64;
  Hash: UInt64;
  BytesRead, I: Integer;
begin
  Result := False;
  AHash := '';
  ASize := 0;
  if not TFile.Exists(AFilePath) then Exit;

  try
    Stream := TFileStream.Create(AFilePath, fmOpenRead or fmShareDenyNone);
    try
      ASize := Stream.Size;
      if ASize < 65536 then Exit;

      Hash := UInt64(ASize);

      // Read first 64 KB
      Stream.Position := 0;
      BytesRead := Stream.Read(Buffer[0], 65536);
      if BytesRead < 65536 then Exit;
      for I := 0 to 8191 do
        Inc(Hash, Buffer[I]);

      // Read last 64 KB
      Stream.Position := Max(0, ASize - 65536);
      BytesRead := Stream.Read(Buffer[0], 65536);
      if BytesRead < 65536 then Exit;
      for I := 0 to 8191 do
        Inc(Hash, Buffer[I]);

      AHash := IntToHex(Int64(Hash), 16).ToLower;
      Result := True;
    finally
      Stream.Free;
    end;
  except
    Result := False;
  end;
end;

{$IFDEF RESTORE_SUBTITLE_OVERFLOW}{$Q+}{$UNDEF RESTORE_SUBTITLE_OVERFLOW}{$ENDIF}

const
  OpenSubtitlesURL = 'https://api.opensubtitles.com/api/v1/';
  OpenSubtitlesAgent = 'VLC Modern v0.1.0';

function NewSubtitleClient(const Job: ISubtitleOperation; out Receiver: THTTPReceiveAdapter): THTTPClient;
var Key, Token: string;
begin
  Receiver := nil;
  Key := Trim(ReadMediaServiceSecret('OpenSubtitlesKey'));
  if Key = '' then raise Exception.Create('Configure OpenSubtitles or set OPENSUBTITLES_API_KEY to enable subtitle downloads');
  Token := Trim(ReadMediaServiceSecret('OpenSubtitlesToken'));
  if (Length(Key)>4096) or (Length(Token)>8192) then raise EConvertError.Create('OpenSubtitles credentials are too long');
  for var C in Key+Token do if (C<' ') or (C=#127) then raise EConvertError.Create('Invalid OpenSubtitles credentials');
  Result := THTTPClient.Create;
  try
    Receiver := Job.Configure(Result, 2 * 1024 * 1024);
    Result.UserAgent := OpenSubtitlesAgent;
    Result.CustomHeaders['Api-Key'] := Key;
    Result.CustomHeaders['Accept'] := 'application/json';
    if Token <> '' then Result.CustomHeaders['Authorization'] := 'Bearer ' + Token;
  except
    Result.OnReceiveData := nil;
    try Result.Free; finally Receiver.Free; Receiver := nil; end;
    raise;
  end;
end;

class function TOpenSubtitlesDownloader.EpisodeSearchParameters(const FileName: string): string;
var
  Name, Title: string;
  Marker, SeasonMarker: TMatch;
  Season, Episode: Integer;
begin
  Result := '';
  var Parsed := ParseMediaName(FileName);
  if Parsed.IsEpisode and (Parsed.Title <> '') then
    Exit(Format('episode_number=%d&query=%s&season_number=%d', [Parsed.Episode,
      TNetEncoding.URL.Encode(LowerCase(Parsed.Title)).Replace('%20', '+'), Parsed.Season]));
  Name := TPath.GetFileNameWithoutExtension(FileName);
  Marker := TRegEx.Match(Name, '(?i)(?:^|[ ._-])s?(\d{1,2})(?:[ ._-]*e|x)(\d{1,3})(?!\d)');
  if Marker.Success then
  begin
    Season := StrToIntDef(Marker.Groups[1].Value, -1);
    Episode := StrToIntDef(Marker.Groups[2].Value, -1);
    Title := Copy(Name, 1, Marker.Index - 1);
  end
  else
  begin
    Marker := TRegEx.Match(Name, '(?i)(?:episode|الحلقة|حلقة)\s*(\d{1,3})(?!\d)');
    if not Marker.Success then Exit;
    Episode := StrToIntDef(Marker.Groups[1].Value, -1);
    SeasonMarker := TRegEx.Match(Name, '(?i)(?:season|الموسم)\s*(\d{1,2})(?!\d)');
    Season := 1;
    if SeasonMarker.Success then Season := StrToIntDef(SeasonMarker.Groups[1].Value, -1);
    Title := Copy(Name, 1, Marker.Index - 1);
    Title := TRegEx.Replace(Title, '(?i)(?:season|الموسم)\s*\d{1,2}', '');
    var LatinTitle := TRegEx.Match(Title, '[A-Za-z][A-Za-z0-9 ._-]*');
    if LatinTitle.Success then Title := LatinTitle.Value;
    Title := TRegEx.Replace(Title, '^مسلسل\s+', '');
  end;
  Title := Trim(TRegEx.Replace(Title, '[ ._-]+', ' '));
  if (Title = '') or (Season < 0) or (Episode < 1) then Exit;
  Result := Format('episode_number=%d&query=%s&season_number=%d', [
    Episode, TNetEncoding.URL.Encode(LowerCase(Title)).Replace('%20','+'), Season]);
end;

function NormalizeSeriesTitle(const Value: string): string;
begin
  Result := Trim(TRegEx.Replace(LowerCase(Value), '[^\p{L}\p{N}]+', ' '));
end;

function SubtitleLanguageList(const Value: string): string;
var Languages: TStringList; Part: string; Valid: Boolean;
begin
  Languages := TStringList.Create;
  try
    Languages.Sorted := True; Languages.Duplicates := dupIgnore;
    for var Token in Copy(Value, 1, 256).Split([',', ';', ' ']) do
    begin
      Part := LowerCase(Trim(Token)); Valid := (Length(Part) >= 2) and (Length(Part) <= 16);
      for var C in Part do if not CharInSet(C, ['a'..'z', '-']) then Valid := False;
      if Valid then Languages.Add(Part);
      if Languages.Count >= 8 then Break;
    end;
    Result := '';
    for Part in Languages do
    begin
      if Result <> '' then Result := Result + ',';
      Result := Result + Part;
    end;
  finally Languages.Free; end;
end;

function SortedSubtitleParameters(const Parameters: string): string;
var Parts: TStringList;
begin
  Parts := TStringList.Create;
  try
    Parts.Sorted := True;
    for var Part in Parameters.Split(['&']) do
      if (Part <> '') and not Part.EndsWith('=') then Parts.Add(Part);
    Result := '';
    for var Part in Parts do
    begin if Result <> '' then Result := Result + '&'; Result := Result + Part; end;
  finally Parts.Free; end;
end;

class procedure TOpenSubtitlesDownloader.RankCandidates(var Matches: TArray<TSubtitleCandidate>;
  const FileName, Languages: string; VideoFPS: Double);
var Name: TMediaName; Release, WantedRelease: string; Preferences: TArray<string>; Rank: Integer;
begin
  if Length(Matches) > 200 then SetLength(Matches, 200);
  Name := ParseMediaName(FileName);
  WantedRelease := NormalizeSeriesTitle(TPath.GetFileNameWithoutExtension(FileName));
  Preferences := LowerCase(Copy(Languages, 1, 256)).Split([',', ';', ' ']);
  for var I := 0 to High(Matches) do
  begin
    var Choice := Matches[I]; Choice.MatchScore := 0;
    if Choice.HashMatched then Inc(Choice.MatchScore, 1000000);
    Rank := 0;
    for var Language in Preferences do
    begin
      if Rank >= 8 then Break;
      if Language = '' then Continue;
      if SameText(Choice.Language, Language) then
      begin Inc(Choice.MatchScore, 100000 - Rank * 10000); Break; end;
      Inc(Rank);
    end;
    Release := Choice.ReleaseName;
    if IsLocalMediaExtension(TPath.GetExtension(Release)) or MatchText(TPath.GetExtension(Release), ['.srt', '.ass', '.ssa', '.sub', '.vtt']) then
      Release := TPath.GetFileNameWithoutExtension(Release);
    Release := NormalizeSeriesTitle(Release);
    if (WantedRelease <> '') and (Release = WantedRelease) then Inc(Choice.MatchScore, 30000);
    if (Name.Year > 0) and (Choice.Year = Name.Year) then Inc(Choice.MatchScore, 1000);
    if Name.IsEpisode and (Choice.Season = Name.Season) and (Choice.Episode = Name.Episode) then
      Inc(Choice.MatchScore, 10000);
    Choice.IdentityMatched := (Name.Title <> '') and
      (NormalizeSeriesTitle(Name.Title) = NormalizeSeriesTitle(Choice.FeatureTitle)) and
      ((Name.IsEpisode and (Choice.Season = Name.Season) and (Choice.Episode = Name.Episode)) or
       (not Name.IsEpisode and (Name.Year > 0) and (Choice.Year = Name.Year)));
    if Choice.IdentityMatched then Inc(Choice.MatchScore, 20000);
    if (VideoFPS > 0) and not IsNan(VideoFPS) and not IsInfinite(VideoFPS) and
      (Choice.FPS > 0) and (Abs(VideoFPS - Choice.FPS) < 0.05) then Inc(Choice.MatchScore, 5000);
    if Choice.Trusted then Inc(Choice.MatchScore, 500);
    if not Choice.MachineTranslated then Inc(Choice.MatchScore, 100);
    Inc(Choice.MatchScore, EnsureRange(Choice.DownloadCount, 0, 99));
    Matches[I] := Choice;
  end;
  TArray.Sort<TSubtitleCandidate>(Matches, TComparer<TSubtitleCandidate>.Construct(
    function(const Left, Right: TSubtitleCandidate): Integer
    begin
      Result := CompareValue(Right.MatchScore, Left.MatchScore);
      if Result = 0 then Result := CompareValue(Left.FileID, Right.FileID);
    end));
end;

class procedure TOpenSubtitlesDownloader.ClearCache;
begin
  SubtitleLock.Enter;
  try SearchCache.Clear; TextCache.Clear; finally SubtitleLock.Leave; end;
end;

function ReadSearchCache(const Key: string; out Matches: TArray<TSubtitleCandidate>): Boolean;
begin
  Result := False; Matches := nil; if Key = '' then Exit;
  SubtitleLock.Enter;
  try
    var Tick := GetTickCount64;
    for var I := SearchCache.Count - 1 downto 0 do
    begin
      var Item := SearchCache[I];
      if Tick >= Item.ExpiresMS then begin SearchCache.Delete(I); Continue; end;
      if Item.Key <> Key then Continue;
      Matches := Copy(Item.Matches, 0, Length(Item.Matches));
      Item.UsedMS := Tick; SearchCache[I] := Item; Exit(True);
    end;
  finally SubtitleLock.Leave; end;
end;

procedure SaveSearchCache(const Key: string; const Matches: TArray<TSubtitleCandidate>);
begin
  if (Key = '') or (Length(Matches) = 0) or (Length(Matches) > 200) then Exit;
  SubtitleLock.Enter;
  try
    for var I := SearchCache.Count - 1 downto 0 do
      if (SearchCache[I].Key = Key) or (GetTickCount64 >= SearchCache[I].ExpiresMS) then SearchCache.Delete(I);
    while SearchCache.Count >= MaximumSearchCacheEntries do
    begin
      var Oldest := 0;
      for var I := 1 to SearchCache.Count - 1 do
        if SearchCache[I].UsedMS < SearchCache[Oldest].UsedMS then Oldest := I;
      SearchCache.Delete(Oldest);
    end;
    var Item := Default(TSubtitleSearchCache); Item.Key := Key; Item.UsedMS := GetTickCount64;
    Item.ExpiresMS := Item.UsedMS + 10 * 60 * 1000;
    Item.Matches := Copy(Matches, 0, Length(Matches)); SearchCache.Add(Item);
  finally SubtitleLock.Leave; end;
end;

function ReadTextCache(FileID: Integer; out Text: string): Boolean;
begin
  Result := False; Text := '';
  SubtitleLock.Enter;
  try
    var Tick := GetTickCount64;
    for var I := TextCache.Count - 1 downto 0 do
    begin
      var Item := TextCache[I];
      if Tick >= Item.ExpiresMS then begin TextCache.Delete(I); Continue; end;
      if Item.FileID <> FileID then Continue;
      Text := Item.Text; Item.UsedMS := Tick; TextCache[I] := Item; Exit(True);
    end;
  finally SubtitleLock.Leave; end;
end;

procedure SaveTextCache(FileID: Integer; const Text: string);
var Total, Bytes, Oldest: Integer;
begin
  Bytes := Length(Text) * SizeOf(Char);
  if (FileID <= 0) or (Bytes = 0) or (Bytes > 2 * 1024 * 1024) then Exit;
  SubtitleLock.Enter;
  try
    for var I := TextCache.Count - 1 downto 0 do
      if (TextCache[I].FileID = FileID) or (GetTickCount64 >= TextCache[I].ExpiresMS) then TextCache.Delete(I);
    repeat
      Total := Bytes; Oldest := 0;
      for var I := 0 to TextCache.Count - 1 do
      begin
        Inc(Total, Length(TextCache[I].Text) * SizeOf(Char));
        if TextCache[I].UsedMS < TextCache[Oldest].UsedMS then Oldest := I;
      end;
      if (TextCache.Count < MaximumTextCacheEntries) and (Total <= MaximumTextCacheBytes) then Break;
      TextCache.Delete(Oldest);
    until False;
    var Item := Default(TSubtitleTextCache); Item.FileID := FileID; Item.Text := Text;
    Item.UsedMS := GetTickCount64; Item.ExpiresMS := Item.UsedMS + 30 * 60 * 1000;
    TextCache.Add(Item);
  finally SubtitleLock.Leave; end;
end;

function ReadCandidates(HTTP: THTTPClient; const Job: ISubtitleOperation; const Parameters: string;
  const ExpectedSeries: string = ''; ExpectedSeason: Integer = -1; ExpectedEpisode: Integer = -1): TArray<TSubtitleCandidate>;
var
  JSON: TJSONValue;
  Data, Files: TJSONArray;
  Entries: TList<TSubtitleCandidate>;
  Choice: TSubtitleCandidate;
  ParentTitle, PageParameters: string;
  Page, TotalPages: Integer;
begin
  Entries := TList<TSubtitleCandidate>.Create;
  try
    Page := 1;
    repeat
      Job.Check;
      PageParameters := Parameters;
      if Page > 1 then
        if ExpectedSeries <> '' then
          PageParameters := Parameters.Replace('&query=', '&page=' + IntToStr(Page) + '&query=')
        else
          PageParameters := Parameters + '&page=' + IntToStr(Page);
      PageParameters := SortedSubtitleParameters(PageParameters);
      var Buffer := TSubtitleBuffer.Create(2 * 1024 * 1024);
      try
        var Response := HTTP.Get(OpenSubtitlesURL + 'subtitles?' + PageParameters, Buffer);
        Job.Check;
        if Response.StatusCode <> 200 then
          raise Exception.CreateFmt('OpenSubtitles search failed (HTTP %d)', [Response.StatusCode]);
        JSON := TJSONObject.ParseJSONValue(Buffer.Text);
      finally Buffer.Free; end;
      try
        if (JSON = nil) or not JSON.TryGetValue<TJSONArray>('data', Data) then
          raise Exception.Create('OpenSubtitles returned an invalid search response');
        TotalPages := 1;
        JSON.TryGetValue<Integer>('total_pages', TotalPages);
        for var Entry in Data do
        begin
          Job.Check;
          if Entries.Count >= 200 then Break;
          if (ExpectedSeries <> '') and
            (not Entry.TryGetValue<string>('attributes.feature_details.parent_title', ParentTitle) or
             (NormalizeSeriesTitle(ParentTitle) <> ExpectedSeries)) then Continue;
          if not Entry.TryGetValue<TJSONArray>('attributes.files', Files) then Continue;
          for var AFile in Files do
          begin
            if Entries.Count >= 200 then Break;
            Choice := Default(TSubtitleCandidate);
            if not AFile.TryGetValue<Integer>('file_id', Choice.FileID) or (Choice.FileID <= 0) then Continue;
            Entry.TryGetValue<string>('attributes.language', Choice.Language);
            Entry.TryGetValue<string>('attributes.feature_details.parent_title', Choice.FeatureTitle);
            if Choice.FeatureTitle = '' then Entry.TryGetValue<string>('attributes.feature_details.title', Choice.FeatureTitle);
            Choice.FeatureTitle := Copy(Choice.FeatureTitle, 1, 512);
            Entry.TryGetValue<string>('attributes.release', Choice.ReleaseName);
            if Choice.ReleaseName = '' then AFile.TryGetValue<string>('file_name', Choice.ReleaseName);
            Choice.ReleaseName := Copy(Choice.ReleaseName, 1, 512);
            Choice.Language := Copy(Choice.Language, 1, 32);
            Entry.TryGetValue<Integer>('attributes.feature_details.year', Choice.Year);
            Entry.TryGetValue<Integer>('attributes.feature_details.season_number', Choice.Season);
            Entry.TryGetValue<Integer>('attributes.feature_details.episode_number', Choice.Episode);
            if ((ExpectedSeason >= 0) and (Choice.Season <> ExpectedSeason)) or
              ((ExpectedEpisode >= 0) and (Choice.Episode <> ExpectedEpisode)) then Continue;
            Entry.TryGetValue<Boolean>('attributes.moviehash_match', Choice.HashMatched);
            if Parameters.Contains('moviehash_match=only') then Choice.HashMatched := True;
            Entry.TryGetValue<Boolean>('attributes.from_trusted', Choice.Trusted);
            Entry.TryGetValue<Boolean>('attributes.hearing_impaired', Choice.HearingImpaired);
            Entry.TryGetValue<Boolean>('attributes.machine_translated', Choice.MachineTranslated);
            Entry.TryGetValue<Integer>('attributes.download_count', Choice.DownloadCount);
            Entry.TryGetValue<Double>('attributes.fps', Choice.FPS);
            if IsNan(Choice.FPS) or IsInfinite(Choice.FPS) or (Choice.FPS < 0) or (Choice.FPS > 240) then Choice.FPS := 0;
            var Duplicate := False;
            for var Existing in Entries do if Existing.FileID = Choice.FileID then begin Duplicate := True; Break; end;
            if Duplicate then Continue;
            Entries.Add(Choice);
          end;
        end;
      finally
        JSON.Free;
      end;
      Inc(Page);
    until (Page > TotalPages) or (Page > 5) or (Entries.Count >= 200);
    Result := Entries.ToArray;
  finally
    Entries.Free;
  end;
end;

function DownloadSubtitleFile(HTTP: THTTPClient; const Job: ISubtitleOperation; FileID: Integer): string;
begin
  Result := '';
  if FileID <= 0 then raise EArgumentException.Create('Invalid subtitle file identity');
  Job.Check;
  var CachedText := '';
  if ReadTextCache(FileID, CachedText) then
  begin
    Result := TPath.Combine(TPath.GetTempPath, 'VLCModern-' + TGUID.NewGuid.ToString + '.srt');
    try
      WriteSubtitleAtomic(Result, CachedText, 4 * 1024 * 1024);
      Job.Check;
    except System.SysUtils.DeleteFile(Result); Result := ''; raise; end;
    Exit;
  end;
  var Link := '';
  var Body := TStringStream.Create(Format('{"file_id":%d,"sub_format":"srt"}', [FileID]), TEncoding.UTF8);
  var Buffer: TSubtitleBuffer := nil;
  try
    Buffer := TSubtitleBuffer.Create(256 * 1024);
    HTTP.CustomHeaders['Content-Type'] := 'application/json';
    var Response := HTTP.Post(OpenSubtitlesURL + 'download', Body, Buffer);
    Job.Check;
    if Response.StatusCode <> 200 then
      raise Exception.CreateFmt('OpenSubtitles download request failed (HTTP %d)', [Response.StatusCode]);
    var Payload := TJSONObject.ParseJSONValue(Buffer.Text);
    try
      if (Payload = nil) or not Payload.TryGetValue<string>('link', Link) or
        not Link.StartsWith('https://', True) or (Length(Link)>8192) then
        raise Exception.Create('OpenSubtitles returned no HTTPS download link');
    finally Payload.Free; end;
  finally Buffer.Free; Body.Free; end;
  // The signed download uses a fresh client without API credentials/redirects.
  var DownloadHTTP := THTTPClient.Create;
  var Receiver: THTTPReceiveAdapter := nil;
  Buffer := nil;
  try
    Buffer := TSubtitleBuffer.Create(10 * 1024 * 1024);
    DownloadHTTP.UserAgent := OpenSubtitlesAgent;
    Receiver := Job.Configure(DownloadHTTP, 10 * 1024 * 1024);
    var Response := DownloadHTTP.Get(Link, Buffer);
    Job.Check;
    if (Response.StatusCode <> 200) or (Buffer.Size <= 0) then
      raise Exception.CreateFmt('Subtitle file download failed (HTTP %d)', [Response.StatusCode]);
    Result := TPath.Combine(TPath.GetTempPath, 'VLCModern-' + TGUID.NewGuid.ToString + '.srt');
    try
      var Bytes: TBytes; SetLength(Bytes,Integer(Buffer.Size));
      Move(Buffer.Memory^,Bytes[0],Length(Bytes));
      var Text:=DecodeSubtitleText(Bytes);
      if Length(ParseSRTCues(Text,50000))=0 then raise EConvertError.Create('Downloaded subtitle contains no valid SRT cues');
      Job.Check; WriteSubtitleAtomic(Result,Text,16*1024*1024);
      Job.Check;
      // Cache normalized text, never signed links, credentials or local paths.
      // Four entries / four MiB / thirty minutes, in memory for this session.
      SaveTextCache(FileID, Text);
    except
      System.SysUtils.DeleteFile(Result); Result := ''; raise;
    end;
  finally
    DownloadHTTP.OnReceiveData := nil;
    try DownloadHTTP.Free; finally Receiver.Free; Buffer.Free; end;
  end;
end;

class procedure TOpenSubtitlesDownloader.SearchAsync(const FileName: string; OnComplete: TSubtitleSearchComplete);
begin SearchAsync(FileName, 'ar,en', OnComplete); end;

class procedure TOpenSubtitlesDownloader.SearchAsync(const FileName, Languages: string; OnComplete: TSubtitleSearchComplete);
begin
  if not StartSubtitleWork(
    procedure(const Job: ISubtitleOperation)
    begin
      var Matches: TArray<TSubtitleCandidate>;
      var ErrorText := ''; var Hash := ''; var Size, Modified: Int64;
      var CacheKey := ''; var FileKey := ''; var LanguageFilter := SubtitleLanguageList(Languages);
      try
        Job.Check;
        if not TFile.Exists(FileName) then raise Exception.Create('Video file not found');
        if ReadMediaFileIdentity(FileName, FileKey, Size, Modified) then
          CacheKey := THashSHA2.GetHashString(FileKey + #0 + LanguageFilter);
        if not ReadSearchCache(CacheKey, Matches) then
        begin
        var Receiver: THTTPReceiveAdapter;
        var HTTP := NewSubtitleClient(Job, Receiver);
        try
          if ComputeMovieHash(FileName, Hash, Size) then
            Matches := ReadCandidates(HTTP, Job, 'languages=' + LanguageFilter +
              '&moviehash=' + Hash + '&moviehash_match=only');
          if Length(Matches)=0 then
          begin
            var Parameters := EpisodeSearchParameters(FileName);
            if Parameters<>'' then
            begin
              var Query := TRegEx.Match(Parameters, '&query=([^&]+)').Groups[1].Value;
              var Season := StrToIntDef(TRegEx.Match(Parameters, 'season_number=(\d+)').Groups[1].Value, -1);
              var Episode := StrToIntDef(TRegEx.Match(Parameters, 'episode_number=(\d+)').Groups[1].Value, -1);
              Matches := ReadCandidates(HTTP, Job, Parameters + '&languages=' + LanguageFilter,
                NormalizeSeriesTitle(TNetEncoding.URL.Decode(Query.Replace('+', '%20'))), Season, Episode);
            end
            else
            begin
              var Name := ParseMediaName(FileName);
              if (Name.Title <> '') and not Name.IsEpisode then
              begin
                Parameters := 'languages=' + LanguageFilter + '&query=' +
                  TNetEncoding.URL.Encode(LowerCase(Name.Title)).Replace('%20', '+') + '&type=movie';
                if Name.Year > 0 then Parameters := Parameters + '&year=' + IntToStr(Name.Year);
                Matches := ReadCandidates(HTTP, Job, Parameters);
              end;
            end;
          end;
        finally
          HTTP.OnReceiveData := nil;
          try HTTP.Free; finally Receiver.Free; end;
        end;
        SaveSearchCache(CacheKey, Matches);
        end;
        RankCandidates(Matches, FileName, Languages);
        if Length(Matches)=0 then ErrorText := 'No matching subtitles found';
      except
        on E: EAbort do Exit;
        on E: Exception do ErrorText := E.Message;
      end;
      Job.Post(procedure begin if Assigned(OnComplete) then OnComplete(Matches, ErrorText); end);
    end, 60000) then
    if Assigned(OnComplete) then OnComplete(nil, 'Another subtitle operation is still finishing.');
end;

class procedure TOpenSubtitlesDownloader.DownloadCandidateAsync(FileID: Integer; OnComplete: TSubDownloadComplete);
begin
  if not StartSubtitleWork(
    procedure(const Job: ISubtitleOperation)
    begin
      var Path := ''; var ErrorText := '';
      try
        Job.Check;
        var Receiver: THTTPReceiveAdapter;
        var HTTP := NewSubtitleClient(Job, Receiver);
        try Path := DownloadSubtitleFile(HTTP, Job, FileID);
        finally
          HTTP.OnReceiveData := nil;
          try HTTP.Free; finally Receiver.Free; end;
        end;
      except
        on E: EAbort do Exit;
        on E: Exception do ErrorText := E.Message;
      end;
      Job.Post(procedure begin if Assigned(OnComplete) then OnComplete(Path, Path<>'', ErrorText); end,
        procedure begin if Path<>'' then System.SysUtils.DeleteFile(Path); end);
    end, 60000) then
    if Assigned(OnComplete) then OnComplete('', False, 'Another subtitle operation is still finishing.');
end;

class procedure TOpenSubtitlesDownloader.DownloadSubtitleAsync(
  const AVideoFilePath, ALanguages: string; OnComplete: TSubDownloadComplete);
begin
  var CompleteSearch: TSubtitleSearchComplete :=
    procedure(const Matches: TArray<TSubtitleCandidate>; const ErrorMsg: string)
    begin
      if ErrorMsg <> '' then
      begin
        if Assigned(OnComplete) then OnComplete('', False, ErrorMsg);
        Exit;
      end;
      for var Choice in Matches do
        if (Choice.HashMatched or Choice.IdentityMatched) and
          ((ALanguages = '') or MatchText(Choice.Language, ALanguages.Split([',', ';', ' ']))) then
        begin
          DownloadCandidateAsync(Choice.FileID, OnComplete);
          Exit;
        end;
      if Assigned(OnComplete) then OnComplete('', False,
        'No unambiguous subtitle in the requested languages. Choose a result from subtitle search.');
    end;
  SearchAsync(AVideoFilePath, ALanguages, CompleteSearch);
end;

class function TOpenSubtitlesDownloader.ParseTranslationResponse(const JSONText: string): string;
begin
  Result := '';
  if Length(JSONText)>256*1024 then raise EConvertError.Create('Translation response exceeds its size limit');
  var JSON := TJSONObject.ParseJSONValue(JSONText);
  try
    if not (JSON is TJSONArray) or (TJSONArray(JSON).Count=0) or
      not (TJSONArray(JSON).Items[0] is TJSONArray) then
      raise EConvertError.Create('The translation service returned an invalid response');
    var Segments := TJSONArray(TJSONArray(JSON).Items[0]);
    if Segments.Count>4096 then raise EConvertError.Create('The translation response is too large');
    for var Segment in Segments do
    begin
      if not (Segment is TJSONArray) or (TJSONArray(Segment).Count=0) or
        not (TJSONArray(Segment).Items[0] is TJSONString) or
        (TJSONArray(Segment).Items[0] is TJSONNumber) then Continue;
      Result := Result + TJSONArray(Segment).Items[0].Value;
      if Length(Result)>32768 then raise EConvertError.Create('The translated cue is too large');
    end;
    if Result='' then raise EConvertError.Create('The translation service returned no text');
  finally JSON.Free; end;
end;

class function TOpenSubtitlesDownloader.ParseCloudTranslationResponse(const JSONText: string;
  ExpectedCount: Integer): TArray<string>;
var Root, Data, Values, Value: TJSONValue;
begin
  Result := nil;
  if (Length(JSONText)>1024*1024) or (ExpectedCount<1) or (ExpectedCount>32) then
    raise EConvertError.Create('Translation response exceeds its limit');
  Root := TJSONObject.ParseJSONValue(JSONText);
  try
    if not (Root is TJSONObject) then raise EConvertError.Create('Invalid translation response');
    Data := TJSONObject(Root).GetValue('data');
    if not (Data is TJSONObject) then raise EConvertError.Create('Missing translation results');
    Values := TJSONObject(Data).GetValue('translations');
    if not (Values is TJSONArray) or (TJSONArray(Values).Count<>ExpectedCount) then
      raise EConvertError.Create('Translation results do not match the requested cues');
    SetLength(Result,ExpectedCount);
    for var I:=0 to ExpectedCount-1 do
    begin
      Value:=TJSONArray(Values).Items[I];
      if not (Value is TJSONObject) then raise EConvertError.Create('Invalid translated cue');
      Value:=TJSONObject(Value).GetValue('translatedText');
      if not (Value is TJSONString) or (Value is TJSONNumber) or
        (Value.Value='') or (Length(Value.Value)>32768) then
        raise EConvertError.Create('Invalid translated cue text');
      Result[I]:=TNetEncoding.HTML.Decode(Value.Value);
    end;
  finally Root.Free; end;
end;

function CleanTranslatedCue(const Value: string): string;
var Lines: TStringList;
begin
  Result:=''; Lines:=TStringList.Create;
  try
    Lines.Text:=Value;
    for var Item in Lines do
    begin
      var Line:=Trim(Item);
      for var I:=1 to Length(Line) do if (Line[I]<' ') or (Line[I]=#127) then Line[I]:=' ';
      Line:=Line.Replace('-->',#$2192);
      if Line='' then Continue;
      if Result<>'' then Result:=Result+#10;
      Result:=Result+Line;
    end;
    if Result='' then raise EConvertError.Create('Translation returned an empty subtitle cue');
  finally Lines.Free; end;
end;

class procedure TOpenSubtitlesDownloader.TranslateSRTAsync(
  const AInputSRTPath, ATargetLang: string; OnComplete: TSubDownloadComplete);
begin
  // Legacy signature cannot prove consent to upload the subtitle or to use a
  // configured billable service. The UI calls the explicit options contract.
  if Assigned(OnComplete) then OnComplete('',False,'Confirm the translation service and text upload before translating subtitles.');
end;

class procedure TOpenSubtitlesDownloader.TranslateSRTWithOptionsAsync(
  const AInputSRTPath, ATargetLang: string; const Options: TSubtitleTranslationOptions;
  OnComplete: TSubDownloadComplete);
begin
  if not Options.Consent then
  begin
    if Assigned(OnComplete) then OnComplete('',False,'Subtitle translation requires explicit text-upload consent.');
    Exit;
  end;
  if not TRegEx.IsMatch(ATargetLang, '\A[a-zA-Z]{2,3}(?:-[a-zA-Z]{2,4})?\z') then
  begin
    if Assigned(OnComplete) then OnComplete('',False,'Invalid translation language');
    Exit;
  end;
  if not StartSubtitleWork(
    procedure(const Job: ISubtitleOperation)
    begin
      var OutputPath:=''; var ErrorText:='';
      var HTTP:THTTPClient:=nil;
      var Receiver:THTTPReceiveAdapter:=nil;
      var Cache:TDictionary<string,string>:=nil;
      try
        try
          Job.Check;
          var Cues:=ParseSRTCues(ReadSubtitleText(AInputSRTPath,2*1024*1024),6000);
          if Length(Cues)=0 then raise EReadError.Create('No valid SRT cues were found');
          var TotalText:=0;
          for var Cue in Cues do
          begin
            if Length(Cue.Text)>8000 then raise EReadError.Create('A subtitle cue exceeds 8,000 characters');
            Inc(TotalText,Length(Cue.Text));
            if TotalText>250000 then raise EReadError.Create('Translation exceeds 250,000 subtitle characters');
          end;
          HTTP:=THTTPClient.Create;
          Receiver:=Job.Configure(HTTP,1024*1024); HTTP.UserAgent:=OpenSubtitlesAgent;
          if Options.Provider=stpGoogleCloud then
          begin
            var Key:=Trim(ReadMediaServiceSecret('TranslationKey'));
            if Key='' then raise Exception.Create('Configure a Google Cloud Translation API key in media services');
            if Length(Key)>4096 then raise EConvertError.Create('Invalid translation API key');
            for var C in Key do if (C<' ') or (C=#127) then raise EConvertError.Create('Invalid translation API key');
            HTTP.CustomHeaders['X-Goog-Api-Key']:=Key;
            HTTP.CustomHeaders['Content-Type']:='application/json; charset=utf-8';
          end;
          Cache:=TDictionary<string,string>.Create;
          var Position:=0;
          while Position<Length(Cues) do
          begin
            Job.Check;
            var Existing:string;
            if Cache.TryGetValue(Cues[Position].Text,Existing) then
            begin Cues[Position].Text:=Existing; Inc(Position); Continue; end;
            if Options.Provider=stpLegacyGoogle then
            begin
              // Explicit best-effort compatibility option; never automatic fallback.
              var URL:='https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl='+
                ATargetLang+'&dt=t&q='+TNetEncoding.URL.Encode(Cues[Position].Text);
              var Buffer:=TSubtitleBuffer.Create(256*1024);
              try
                var Response:=HTTP.Get(URL,Buffer); Job.Check;
                if Response.StatusCode<>200 then raise Exception.CreateFmt('Subtitle translation failed (HTTP %d)',[Response.StatusCode]);
                var Text:=CleanTranslatedCue(ParseTranslationResponse(Buffer.Text));
                Cache.AddOrSetValue(Cues[Position].Text,Text); Cues[Position].Text:=Text;
              finally Buffer.Free; end;
              Inc(Position); Continue;
            end;
            var Count:=0; var Characters:=0;
            while (Position+Count<Length(Cues)) and (Count<32) do
            begin
              var Size:=Length(Cues[Position+Count].Text);
              if (Count>0) and (Characters+Size>12000) then Break;
              Inc(Characters,Size); Inc(Count);
            end;
            var Payload:=TJSONObject.Create;
            var Buffer:TSubtitleBuffer:=nil;
            var Body:TStringStream:=nil;
            try
              var Phrases:=TJSONArray.Create;
              Payload.AddPair('q',Phrases);
              for var I:=0 to Count-1 do Phrases.Add(Cues[Position+I].Text);
              Payload.AddPair('target',ATargetLang); Payload.AddPair('format','text');
              Payload.AddPair('model','nmt');
              Body:=TStringStream.Create(Payload.ToJSON,TEncoding.UTF8);
              Buffer:=TSubtitleBuffer.Create(1024*1024);
              var Response:=HTTP.Post('https://translation.googleapis.com/language/translate/v2',Body,Buffer);
              Job.Check;
              if Response.StatusCode<>200 then
                raise Exception.CreateFmt('Translation service returned HTTP %d; check the API key, quota and billing',[Response.StatusCode]);
              var Values:=ParseCloudTranslationResponse(Buffer.Text,Count);
              for var I:=0 to Count-1 do
              begin
                var Text:=CleanTranslatedCue(Values[I]);
                Cache.AddOrSetValue(Cues[Position+I].Text,Text); Cues[Position+I].Text:=Text;
              end;
            finally Buffer.Free; Body.Free; Payload.Free; end;
            Inc(Position,Count);
          end;
          Job.Check;
          OutputPath:=TPath.Combine(TPath.GetTempPath,'VLCModern-'+TGUID.NewGuid.ToString+'.'+ATargetLang+'.translated.srt');
          try WriteSubtitleAtomic(OutputPath,SRTCuesText(Cues),8*1024*1024); Job.Check;
          except System.SysUtils.DeleteFile(OutputPath); OutputPath:=''; raise; end;
        except
          on E:EAbort do Exit;
          on E:Exception do ErrorText:=E.Message;
        end;
      finally
        if HTTP<>nil then HTTP.OnReceiveData:=nil;
        try HTTP.Free; finally Receiver.Free; Cache.Free; end;
      end;
      Job.Post(procedure
        begin if Assigned(OnComplete) then OnComplete(OutputPath,(OutputPath<>'') and (ErrorText=''),ErrorText); end,
        procedure begin if OutputPath<>'' then System.SysUtils.DeleteFile(OutputPath); end);
    end,15*60*1000) then
    if Assigned(OnComplete) then OnComplete('',False,'Another subtitle operation is still finishing.');
end;

initialization
  SubtitleLock := TCriticalSection.Create;
  SubtitleIdle := TEvent.Create(nil, True, True, '');
  SearchCache := TList<TSubtitleSearchCache>.Create;
  TextCache := TList<TSubtitleTextCache>.Create;
finalization
  TOpenSubtitlesDownloader.Shutdown(INFINITE);
  SearchCache.Free;
  TextCache.Free;
  SubtitleIdle.Free;
  SubtitleLock.Free;
end.
