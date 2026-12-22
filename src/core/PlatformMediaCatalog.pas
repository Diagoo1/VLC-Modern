unit PlatformMediaCatalog;

interface

uses System.SysUtils, SeekPreviewModel;

type
  TPlatformPlaybackPolicy = record
    MaxHeight, MaxFPS, MaxBitrateKbps: Integer;
    AudioOnly, AllowSeparate, PreferAVC, AllowVP9, AllowAV1, AllowHEVC, AllowHDR: Boolean;
    FormatID, CaptionLanguages: string;
  end;
  TPlatformStream = record
    FormatID, URL, Protocol, Extension, VideoCodec, AudioCodec: string;
    UserAgent, Referrer, DynamicRange: string;
    Cookie: string; // TikTok only: Cookie header for the media CDN (never logged)
    Width, Height, FPS, BitrateKbps: Integer;
    HasVideo, HasAudio, HasDRM: Boolean;
  end;
  // A manual rendition or an automatic recovery belongs to one source only.
  // It must never become the user's preferences for the next video.
  TPlatformPolicyOverride = record
  private
    FOriginalURL: string;
    FPolicy: TPlatformPlaybackPolicy;
    FActive: Boolean;
  public
    procedure Clear;
    function SelectFormat(const OriginalURL: string; const Stream: TPlatformStream): Boolean;
    procedure AssignPolicy(const OriginalURL: string; const Policy: TPlatformPlaybackPolicy);
    function ForMedia(const OriginalURL: string;
      const Preferences: TPlatformPlaybackPolicy): TPlatformPlaybackPolicy;
    function AppliesTo(const OriginalURL: string): Boolean;
  end;
  TPlatformRecoveryBudget = record
  private
    FStableID: string;
    FAttempts: Integer;
    FNextAllowedMS: UInt64;
    FInFlight: Boolean;
  public
    procedure Reset(const StableID: string);
    function TryBegin(const StableID: string; NowMS: UInt64): Boolean;
    procedure Complete(const StableID: string);
    property Attempts: Integer read FAttempts;
  end;
  TPlatformChapter = record
    Title: string;
    StartMS, EndMS: Int64;
  end;
  TPlatformCaption = record
    Language, Name, URL, Extension, UserAgent, Referrer: string;
  end;
  TPlatformMediaCatalog = record
    ID, ExtractorKey, StableID, OriginalURL, Title: string;
    DurationMS: Int64;
    IsLive, IsUpcoming: Boolean;
    Formats: TArray<TPlatformStream>;
    Chapters: TArray<TPlatformChapter>;
    Captions: TArray<TPlatformCaption>;
    Previews: TArray<TSeekPreviewTrack>;
  end;
  TPlatformPlaylistEntry = record
    ID, URL, Title: string;
    Index: Integer;
    DurationMS: Int64;
  end;
  TPlatformPlaylistPage = record
    OriginalURL: string;
    StartIndex, NextIndex: Integer;
    HasMore: Boolean;
    Entries: TArray<TPlatformPlaylistEntry>;
  end;

// No GPU capability is inferred from available RAM. The caller supplies actual
// policy or an explicit user choice. A height cap selects a cheaper source.
function DefaultPlatformPlaybackPolicy: TPlatformPlaybackPolicy;
function PlatformPolicyForHeight(Height: Integer; AudioOnly: Boolean = False): TPlatformPlaybackPolicy;
function ValidPlatformHTTPURL(const Value: string): Boolean;
function SafePlatformHeader(const Value: string): Boolean;
function PlatformSupportedSiteURL(const Value: string): Boolean;
function NormalizedCaptionLanguages(const Value: string): string;
function ParsePlatformCatalog(const Output, OriginalURL: string;
  out Catalog: TPlatformMediaCatalog; out ErrorText: string): Boolean;
function SelectPlatformStreams(const Catalog: TPlatformMediaCatalog;
  const Policy: TPlatformPlaybackPolicy; out Video, Audio: TPlatformStream;
  out ErrorText: string): Boolean;
function TryLighterPlatformPolicy(const Formats: TArray<TPlatformStream>;
  const CurrentPolicy: TPlatformPlaybackPolicy; CurrentHeight, CurrentFPS: Integer;
  out Policy: TPlatformPlaybackPolicy): Boolean;
function ParsePlatformPlaylist(const Output, OriginalURL: string; StartIndex, PageSize: Integer;
  out Page: TPlatformPlaylistPage; out ErrorText: string): Boolean;
function PlatformURLExpiry(const URL: string): Int64;
function PlatformTikTokMediaHost(const URL: string): Boolean;
function PlatformHLSHighFPS(const Stream: TPlatformStream): Boolean;

implementation

uses System.Classes, System.JSON, System.Math, System.StrUtils, System.Net.URLClient,
  System.Generics.Collections, System.Hash, SeekPreviewManifest;

const
  MaxOutputCharacters = 1024 * 1024;
  MaxFormats = 256;
  MaxChapters = 512;
  MaxCaptions = 16;
  MaxPreviewCharacters = 196608;

function ValidPlatformHTTPURL(const Value: string): Boolean;
begin
  Result := False;
  if (Value = '') or (Length(Value) > 16384) then Exit;
  for var C in Value do
    if (C <= ' ') or (C = #127) or CharInSet(C, ['"', '\']) then Exit;
  try
    var URI := TURI.Create(Value);
    Result := ((LowerCase(URI.Scheme) = 'http') or (LowerCase(URI.Scheme) = 'https')) and
      (URI.Host <> '') and (URI.UserName = '') and (URI.Password = '');
  except Result := False; end;
end;

function SafePlatformHeader(const Value: string): Boolean;
begin
  Result := Length(Value) <= 2048;
  if not Result then Exit;
  for var C in Value do if (C < ' ') or (C = #127) then Exit(False);
end;

function PlatformSupportedSiteURL(const Value: string): Boolean;
const Domains: array[0..6] of string = ('youtube.com', 'youtu.be', 'twitch.tv',
  'vimeo.com', 'dailymotion.com', 'soundcloud.com', 'tiktok.com');
begin
  Result := False;
  if not ValidPlatformHTTPURL(Value) then Exit;
  try
    var Host := LowerCase(TURI.Create(Value).Host);
    for var Domain in Domains do
      if (Host = Domain) or Host.EndsWith('.' + Domain) then Exit(True);
  except Result := False; end;
end;

function TextValue(Data: TJSONObject; const Name: string): string;
var Value: TJSONValue;
begin
  Result := '';
  if Data = nil then Exit;
  Value := Data.GetValue(Name);
  if Value is TJSONString then Result := Value.Value;
end;

function NumberValue(Data: TJSONObject; const Name: string; Maximum: Double): Double;
var Value: TJSONValue; Number: Double;
begin
  Result := 0;
  if Data = nil then Exit;
  Value := Data.GetValue(Name);
  if not (Value is TJSONNumber) then Exit;
  if not TryStrToFloat(Value.Value, Number, TFormatSettings.Invariant) or
    IsNan(Number) or IsInfinite(Number) or (Number < 0) or (Number > Maximum) then Exit;
  Result := Number;
end;

function TrueValue(Data: TJSONObject; const Name: string): Boolean;
var Value: TJSONValue;
begin
  Result := False;
  if Data = nil then Exit;
  Value := Data.GetValue(Name);
  Result := (Value is TJSONBool) and SameText(Value.Value, 'true');
end;

function CleanText(const Value: string; Maximum: Integer): string;
begin
  Result := Copy(Value, 1, Maximum);
  for var I := 1 to Length(Result) do
    if (Result[I] < ' ') or (Result[I] = #127) then Result[I] := ' ';
end;

function IdentityText(const Value: string): Boolean;
begin
  Result := (Value <> '') and (Length(Value) <= 160);
  if not Result then Exit;
  for var C in Value do
    if not CharInSet(C, ['A'..'Z', 'a'..'z', '0'..'9', '_', '-', '.', ':']) then Exit(False);
end;

function DefaultPlatformPlaybackPolicy: TPlatformPlaybackPolicy;
begin
  Result := Default(TPlatformPlaybackPolicy);
  Result.MaxHeight := 1080; Result.MaxFPS := 30;
  Result.AllowSeparate := True; Result.PreferAVC := True;
  Result.AllowVP9 := True;
  Result.CaptionLanguages := 'ar,en';
end;

function PlatformPolicyForHeight(Height: Integer; AudioOnly: Boolean): TPlatformPlaybackPolicy;
begin
  Result := DefaultPlatformPlaybackPolicy;
  if (Height <> 360) and (Height <> 480) and (Height <> 720) and
    (Height <> 1080) and (Height <> 1440) and (Height <> 2160) then Height := 1080;
  Result.MaxHeight := Height;
  if Height > 1080 then Result.MaxFPS := 60;
  Result.AudioOnly := AudioOnly;
end;

procedure TPlatformPolicyOverride.Clear;
begin
  FOriginalURL := ''; FPolicy := Default(TPlatformPlaybackPolicy); FActive := False;
end;

function TPlatformPolicyOverride.AppliesTo(const OriginalURL: string): Boolean;
begin
  Result := FActive and (FOriginalURL = OriginalURL);
end;

function TPlatformPolicyOverride.SelectFormat(const OriginalURL: string;
  const Stream: TPlatformStream): Boolean;
var Policy: TPlatformPlaybackPolicy;
begin
  Result := False;
  if not PlatformSupportedSiteURL(OriginalURL) or Stream.HasDRM or
    not Stream.HasVideo or (Stream.FormatID = '') or
    not ValidPlatformHTTPURL(Stream.URL) or (Stream.Height < 1) or (Stream.Height > 2160) then Exit;
  Policy := DefaultPlatformPlaybackPolicy;
  Policy.MaxHeight := Stream.Height;
  Policy.MaxFPS := Stream.FPS;
  Policy.FormatID := Stream.FormatID;
  Policy.AllowVP9 := StartsText('vp9', Stream.VideoCodec) or StartsText('vp09', Stream.VideoCodec);
  Policy.AllowAV1 := StartsText('av01', Stream.VideoCodec) or StartsText('av1', Stream.VideoCodec);
  Policy.AllowHEVC := StartsText('hev', Stream.VideoCodec) or StartsText('hvc', Stream.VideoCodec);
  Policy.AllowHDR := (Stream.DynamicRange <> '') and not SameText(Stream.DynamicRange, 'SDR');
  AssignPolicy(OriginalURL, Policy);
  Result := True;
end;

procedure TPlatformPolicyOverride.AssignPolicy(const OriginalURL: string;
  const Policy: TPlatformPlaybackPolicy);
begin
  Clear;
  if not PlatformSupportedSiteURL(OriginalURL) then Exit;
  FOriginalURL := OriginalURL; FPolicy := Policy; FActive := True;
end;

function TPlatformPolicyOverride.ForMedia(const OriginalURL: string;
  const Preferences: TPlatformPlaybackPolicy): TPlatformPlaybackPolicy;
begin
  Result := Preferences;
  if not AppliesTo(OriginalURL) then Exit;
  Result := FPolicy;
  // Network/bandwidth, captions and actual slave support remain global limits.
  Result.AllowSeparate := Preferences.AllowSeparate;
  Result.MaxBitrateKbps := Preferences.MaxBitrateKbps;
  Result.CaptionLanguages := Preferences.CaptionLanguages;
end;

procedure TPlatformRecoveryBudget.Reset(const StableID: string);
begin
  FStableID := StableID; FAttempts := 0; FNextAllowedMS := 0; FInFlight := False;
end;

function TPlatformRecoveryBudget.TryBegin(const StableID: string; NowMS: UInt64): Boolean;
begin
  Result := False;
  if StableID = '' then Exit;
  if StableID <> FStableID then Reset(StableID);
  if FInFlight or (FAttempts >= 2) or (NowMS < FNextAllowedMS) then Exit;
  Inc(FAttempts); FInFlight := True;
  FNextAllowedMS := NowMS + 30000;
  Result := True;
end;

procedure TPlatformRecoveryBudget.Complete(const StableID: string);
begin
  if StableID = FStableID then FInFlight := False;
end;

function NormalizedCaptionLanguages(const Value: string): string;
var Count: Integer; Language: string; Valid: Boolean;
begin
  Result := ''; Count := 0;
  for var Part in Value.Split([',']) do
  begin
    Language := Trim(Part);
    Valid := (Length(Language) >= 2) and (Length(Language) <= 16) and
      CharInSet(Language[1], ['a'..'z', 'A'..'Z']) and
      not EndsStr('-', Language) and not ContainsStr(Language, '--');
    for var C in Language do
      if not CharInSet(C, ['a'..'z', 'A'..'Z', '0'..'9', '-']) then Valid := False;
    if not Valid then Continue;
    if Result <> '' then Result := Result + ',';
    Result := Result + Language;
    Inc(Count); if Count >= 3 then Break;
  end;
  if Result = '' then Result := 'ar,en';
end;

function ReadHeaders(Data: TJSONObject; const DefaultAgent, DefaultReferrer: string;
  out Agent, Referrer: string): Boolean;
var Headers: TJSONValue;
begin
  Result := False; Agent := DefaultAgent; Referrer := DefaultReferrer;
  Headers := Data.GetValue('http_headers');
  if (Headers <> nil) and not (Headers is TJSONNull) then
  begin
    if not (Headers is TJSONObject) then Exit;
    // LibVLC's public external-audio API cannot isolate arbitrary authorization
    // per input. Do not silently convert such requirements into shared options.
    for var Pair in TJSONObject(Headers) do
      if SameText(Pair.JsonString.Value, 'Authorization') or
         SameText(Pair.JsonString.Value, 'Cookie') or
         SameText(Pair.JsonString.Value, 'Origin') then
        if (Pair.JsonValue <> nil) and (Pair.JsonValue.Value <> '') then Exit;
    var A := TextValue(TJSONObject(Headers), 'User-Agent');
    var R := TextValue(TJSONObject(Headers), 'Referer');
    if A <> '' then Agent := A;
    if R <> '' then Referrer := R;
  end;
  Result := SafePlatformHeader(Agent) and SafePlatformHeader(Referrer) and
    ((Referrer = '') or ValidPlatformHTTPURL(Referrer));
end;

function PlatformTikTokMediaHost(const URL: string): Boolean;
begin
  Result := False;
  try
    var U := TURI.Create(URL); var H := LowerCase(U.Host);
    if not SameText(U.Scheme, 'https') then Exit;
    for var D in ['tiktok.com', 'tiktokcdn.com', 'tiktokcdn-us.com', 'tiktokv.com'] do
      if (H = D) or H.EndsWith('.' + D) then Exit(True);
  except Result := False; end;
end;

function CookieHeader(const SetCookies: string): string;
// yt-dlp reports cookies in Set-Cookie form ("a=1; Domain=..; Path=/; b="2"").
// Keep name=value pairs only, values unquoted (the CDN refuses quoted values).
begin
  Result := '';
  if (SetCookies = '') or (Length(SetCookies) > 8192) or SetCookies.Contains(#13) or SetCookies.Contains(#10) then Exit;
  for var Part in SetCookies.Split([';']) do
  begin
    var P := Trim(Part); var Eq := Pos('=', P);
    if Eq < 2 then Continue;
    var Name := Trim(Copy(P, 1, Eq - 1)); var Value := Trim(Copy(P, Eq + 1, MaxInt));
    if MatchText(Name, ['Domain', 'Path', 'Expires', 'Max-Age', 'SameSite', 'Secure', 'HttpOnly']) then Continue;
    if (Length(Value) >= 2) and Value.StartsWith('"') and Value.EndsWith('"') then Value := Copy(Value, 2, Length(Value) - 2);
    if Result <> '' then Result := Result + '; ';
    Result := Result + Name + '=' + Value;
  end;
end;

function ReadStream(Data: TJSONObject; const Agent, Referrer: string;
  out Stream: TPlatformStream): Boolean;
begin
  Result := False; Stream := Default(TPlatformStream);
  Stream.FormatID := TextValue(Data, 'format_id');
  Stream.URL := TextValue(Data, 'url');
  Stream.Protocol := LowerCase(TextValue(Data, 'protocol'));
  Stream.Extension := LowerCase(TextValue(Data, 'ext'));
  Stream.VideoCodec := LowerCase(TextValue(Data, 'vcodec'));
  Stream.AudioCodec := LowerCase(TextValue(Data, 'acodec'));
  Stream.DynamicRange := UpperCase(TextValue(Data, 'dynamic_range'));
  // Vimeo serves FairPlay (SAMPLE-AES, cbcs) HLS under /playlist/drm/ without
  // yt-dlp setting has_drm; LibVLC cannot decode it (black picture, no clock).
  Stream.HasDRM := TrueValue(Data, 'has_drm') or ContainsText(Stream.URL, '/playlist/drm/');
  if PlatformTikTokMediaHost(Stream.URL) then Stream.Cookie := CookieHeader(TextValue(Data, 'cookies'));
  Stream.Width := Trunc(NumberValue(Data, 'width', 16384));
  Stream.Height := Trunc(NumberValue(Data, 'height', 16384));
  Stream.FPS := Ceil(NumberValue(Data, 'fps', 240));
  Stream.BitrateKbps := Ceil(NumberValue(Data, 'tbr', 1000000));
  Stream.HasVideo := (Stream.VideoCodec <> '') and (Stream.VideoCodec <> 'none') and
    (Stream.VideoCodec <> 'images');
  Stream.HasAudio := (Stream.AudioCodec <> '') and (Stream.AudioCodec <> 'none');
  // yt-dlp marks audio-only renditions with vcodec "none"; some providers (Vimeo
  // HLS, YouTube HLS 233/234) publish no audio codec name for them.
  if not Stream.HasAudio and (Stream.VideoCodec = 'none') and (Stream.AudioCodec = '') then
    Stream.HasAudio := True;
  if not IdentityText(Stream.FormatID) or not ValidPlatformHTTPURL(Stream.URL) or Stream.HasDRM or
    not (Stream.HasVideo or Stream.HasAudio) or (Length(Stream.VideoCodec) > 128) or
    (Length(Stream.AudioCodec) > 128) or (Length(Stream.Extension) > 16) then Exit;
  // Fragment lists require a downloader/manifest adapter; their base URL is not
  // a complete playable file. Never hand a DASH fragment template to the player.
  if not MatchText(Stream.Protocol, ['http', 'https', 'm3u8', 'm3u8_native']) then Exit;
  if Stream.HasVideo and ((Stream.Height = 0) or (Stream.Width = 0)) then Exit;
  Result := ReadHeaders(Data, Agent, Referrer, Stream.UserAgent, Stream.Referrer);
end;

function JsonRow(const Row, Prefix: string; out Value: TJSONValue): Boolean;
begin
  Value := nil;
  Result := Row.StartsWith(Prefix);
  if Result then Value := TJSONObject.ParseJSONValue(Copy(Row, Length(Prefix) + 1, MaxInt));
end;

function ReadPreviewTrack(Data: TJSONObject; const Agent, Referrer, StableID: string;
  DurationMS: Int64; out Track: TSeekPreviewTrack; out Score: Int64): Boolean;
var URLs, Durations: TJSONValue; Cues: TList<TSeekPreviewCue>;
  W, H, Columns, Rows, Cells, Count: Integer; FPS, Cursor, Duration, Start, Finish: Double;
  ID, URL: string; Cue: TSeekPreviewCue;
begin
  Result := False; Track := Default(TSeekPreviewTrack); Score := High(Int64);
  if (TextValue(Data, 'protocol') <> 'mhtml') or TrueValue(Data, 'has_drm') or (DurationMS <= 0) then Exit;
  ID := TextValue(Data, 'format_id'); if not IdentityText(ID) then Exit;
  W := Trunc(NumberValue(Data, 'width', 1024)); H := Trunc(NumberValue(Data, 'height', 1024));
  Columns := Trunc(NumberValue(Data, 'columns', 64)); Rows := Trunc(NumberValue(Data, 'rows', 64));
  FPS := NumberValue(Data, 'fps', 60);
  if (W < 1) or (H < 1) or (Columns < 1) or (Rows < 1) or (FPS <= 0) or
    (Int64(W) * Columns > 8192) or (Int64(H) * Rows > 8192) or
    (Int64(W) * H * Columns * Rows > SeekPreviewMaximumImagePixels) then Exit;
  Cells := Columns * Rows;
  URLs := Data.GetValue('fragments.:256.url'); Durations := Data.GetValue('fragments.:256.duration');
  if not (URLs is TJSONArray) or not (Durations is TJSONArray) or
    (TJSONArray(URLs).Count = 0) or (TJSONArray(URLs).Count > 256) or
    (TJSONArray(URLs).Count <> TJSONArray(Durations).Count) then Exit;
  if not ReadHeaders(Data, Agent, Referrer, Track.UserAgent, Track.Referrer) then Exit;
  Cues := TList<TSeekPreviewCue>.Create;
  try
    Cursor := 0;
    for var I := 0 to TJSONArray(URLs).Count - 1 do
    begin
      if not (TJSONArray(URLs).Items[I] is TJSONString) or
        not (TJSONArray(Durations).Items[I] is TJSONNumber) then Exit;
      URL := TJSONArray(URLs).Items[I].Value;
      if not ValidSeekPreviewURL(URL) or not URL.StartsWith('https://', True) then Exit;
      if not TryStrToFloat(TJSONArray(Durations).Items[I].Value, Duration, TFormatSettings.Invariant) or
        IsNan(Duration) or IsInfinite(Duration) or (Duration <= 0) or
        (Duration > 31536000) or (Duration * FPS > Cells + 0.001) or
        ((Cursor + Duration) * 1000 > DurationMS + 1000) then Exit;
      Count := Min(Cells, Ceil(Duration * FPS - 0.00000001));
      if (Count < 1) or (Count > SeekPreviewMaximumCues - Cues.Count) then Exit;
      for var J := 0 to Count - 1 do
      begin
        Start := Cursor + J / FPS; Finish := Min(Cursor + Duration, Cursor + (J + 1) / FPS);
        Cue := Default(TSeekPreviewCue); Cue.URL := URL;
        Cue.StartMS := Round(Start * 1000); Cue.EndMS := Min(DurationMS, Round(Finish * 1000));
        Cue.X := (J mod Columns) * W; Cue.Y := (J div Columns) * H; Cue.Width := W; Cue.Height := H;
        if Cue.EndMS > Cue.StartMS then Cues.Add(Cue);
      end;
      Cursor := Cursor + Duration;
    end;
    if Cues.Count = 0 then Exit;
    Track.ID := StableID + ':storyboard:' + ID; Track.Kind := ptkCues;
    Track.HeaderOrigin := Cues[0].URL;
    Track.Cues := Cues.ToArray;
    // Prefer a source tile close to the existing 176px UI, then smaller sheets.
    Score := Abs(W - SeekPreviewWidth) * Int64(100000000) + Int64(W) * H * Cells;
    Result := True;
  finally Cues.Free; if not Result then Track := Default(TSeekPreviewTrack); end;
end;

function ReadPreviewTracks(const JSON, Agent, Referrer, StableID: string;
  DurationMS: Int64): TArray<TSeekPreviewTrack>;
var Value: TJSONValue; Tracks: TList<TSeekPreviewTrack>; Scores: TList<Int64>;
  Track: TSeekPreviewTrack; Score: Int64; Position: Integer;
begin
  Result := nil; Value := nil;
  if (JSON = '') or (Length(JSON) > MaxPreviewCharacters) or (DurationMS <= 0) then Exit;
  Tracks := TList<TSeekPreviewTrack>.Create; Scores := TList<Int64>.Create;
  try
    try
      Value := TJSONObject.ParseJSONValue(JSON);
      if not (Value is TJSONArray) or (TJSONArray(Value).Count > SeekPreviewMaximumTracks) then Exit;
      for var Item in TJSONArray(Value) do
        if (Item is TJSONObject) and ReadPreviewTrack(TJSONObject(Item), Agent, Referrer, StableID,
          DurationMS, Track, Score) then
        begin
          Position := 0;
          while (Position < Scores.Count) and (Scores[Position] <= Score) do Inc(Position);
          Tracks.Insert(Position, Track); Scores.Insert(Position, Score);
        end;
      Result := Tracks.ToArray;
    except Result := nil; end;
  finally Value.Free; Tracks.Free; Scores.Free; end;
end;

function ParsePlatformCatalog(const Output, OriginalURL: string;
  out Catalog: TPlatformMediaCatalog; out ErrorText: string): Boolean;
var Rows: TStringList; Info, Formats, Chapters, Subs, Value: TJSONValue;
  Agent, Referrer: string; Streams: TList<TPlatformStream>;
  ChapterList: TList<TPlatformChapter>; Captions: TList<TPlatformCaption>;
  FormatIDs: TDictionary<string, Boolean>; SeenInfo, SeenFormats, SeenChapters, SeenSubs: Boolean;
  PreviewText: string; SeenPreview, InvalidPreview: Boolean; CoreCharacters: Integer;
  DRMCount: Integer;
begin
  DRMCount := 0;
  Result := False; Catalog := Default(TPlatformMediaCatalog);
  ErrorText := 'The platform returned invalid or unsupported media metadata.';
  // Optional storyboard output has its own budget and may be invalid/truncated.
  // The original core metadata budget remains independent of this optional row.
  if (Length(Output) > 2 * MaxOutputCharacters) or not PlatformSupportedSiteURL(OriginalURL) then Exit;
  Rows := TStringList.Create; Streams := TList<TPlatformStream>.Create;
  ChapterList := TList<TPlatformChapter>.Create; Captions := TList<TPlatformCaption>.Create;
  FormatIDs := TDictionary<string, Boolean>.Create;
  Info := nil; Formats := nil; Chapters := nil; Subs := nil;
  SeenInfo := False; SeenFormats := False; SeenChapters := False; SeenSubs := False;
  PreviewText := ''; SeenPreview := False; InvalidPreview := False; CoreCharacters := 0;
  try
    Rows.Text := Output;
    for var Row in Rows do
    begin
      if Row.StartsWith('VLC_PREVIEWS:') then
      begin
        if SeenPreview or (Length(Row) > MaxPreviewCharacters + Length('VLC_PREVIEWS:')) then InvalidPreview := True
        else PreviewText := Copy(Row, Length('VLC_PREVIEWS:') + 1, MaxInt);
        SeenPreview := True; Continue;
      end;
      Inc(CoreCharacters, Length(Row) + 1);
      if CoreCharacters > MaxOutputCharacters then Exit;
      if JsonRow(Row, 'VLC_INFO:', Value) then
      begin if SeenInfo then begin Value.Free; Exit; end; SeenInfo := True; Info := Value; end
      else if JsonRow(Row, 'VLC_FORMATS:', Value) then
      begin if SeenFormats then begin Value.Free; Exit; end; SeenFormats := True; Formats := Value; end
      else if JsonRow(Row, 'VLC_CHAPTERS:', Value) then
      begin if SeenChapters then begin Value.Free; Exit; end; SeenChapters := True; Chapters := Value; end
      else if JsonRow(Row, 'VLC_SUBS:', Value) then
      begin if SeenSubs then begin Value.Free; Exit; end; SeenSubs := True; Subs := Value; end;
    end;
    if not (Info is TJSONObject) or not (Formats is TJSONArray) then Exit;
    var Data := TJSONObject(Info);
    Catalog.ID := TextValue(Data, 'id'); Catalog.ExtractorKey := TextValue(Data, 'extractor_key');
    if not IdentityText(Catalog.ID) or not IdentityText(Catalog.ExtractorKey) then Exit;
    Catalog.StableID := 'platform:' + LowerCase(Catalog.ExtractorKey) + ':' + Catalog.ID;
    Catalog.OriginalURL := OriginalURL;
    Catalog.Title := CleanText(TextValue(Data, 'title'), 4096);
    Catalog.DurationMS := Trunc(NumberValue(Data, 'duration', 31536000) * 1000);
    Catalog.IsLive := TrueValue(Data, 'is_live') or (TextValue(Data, 'live_status') = 'is_live');
    Catalog.IsUpcoming := TextValue(Data, 'live_status') = 'is_upcoming';
    if not ReadHeaders(Data, '', '', Agent, Referrer) then Exit;
    if TJSONArray(Formats).Count > MaxFormats then Exit;
    for var Item in TJSONArray(Formats) do
      if Item is TJSONObject then
      begin
        var Stream: TPlatformStream;
        if (TJSONObject(Item).GetValue('has_drm') is TJSONTrue) or
          ContainsText(TextValue(TJSONObject(Item), 'url'), '/playlist/drm/') then Inc(DRMCount);
        if ReadStream(TJSONObject(Item), Agent, Referrer, Stream) and
          not FormatIDs.ContainsKey(Stream.FormatID) then
        begin Streams.Add(Stream); FormatIDs.Add(Stream.FormatID, True); end;
      end;
    if Streams.Count = 0 then
    begin
      if DRMCount > 0 then ErrorText := 'This video is DRM-protected and can only be played on its website.'
      else ErrorText := 'No supported clear HTTP or HLS rendition is available.';
      Exit;
    end;
    if Chapters is TJSONArray then
    begin
      if TJSONArray(Chapters).Count > MaxChapters then Exit;
      var LastStart: Int64 := -1;
      for var Item in TJSONArray(Chapters) do if Item is TJSONObject then
      begin
        var Chapter := Default(TPlatformChapter);
        Chapter.Title := CleanText(TextValue(TJSONObject(Item), 'title'), 256);
        Chapter.StartMS := Trunc(NumberValue(TJSONObject(Item), 'start_time', 31536000) * 1000);
        Chapter.EndMS := Trunc(NumberValue(TJSONObject(Item), 'end_time', 31536000) * 1000);
        if (Chapter.StartMS > LastStart) and (Chapter.EndMS > Chapter.StartMS) and
          ((Catalog.DurationMS = 0) or (Chapter.EndMS <= Catalog.DurationMS + 1000)) then
        begin ChapterList.Add(Chapter); LastStart := Chapter.StartMS; end;
      end;
    end;
    if Subs is TJSONObject then
      for var Pair in TJSONObject(Subs) do
      begin
        if Captions.Count >= MaxCaptions then Break;
        if not (Pair.JsonValue is TJSONObject) then Continue;
        var Caption := Default(TPlatformCaption);
        var Sub := TJSONObject(Pair.JsonValue);
        Caption.Language := CleanText(Pair.JsonString.Value, 32);
        Caption.Name := CleanText(TextValue(Sub, 'name'), 128);
        Caption.URL := TextValue(Sub, 'url'); Caption.Extension := LowerCase(TextValue(Sub, 'ext'));
        if not Caption.URL.StartsWith('https://', True) or not ValidPlatformHTTPURL(Caption.URL) or
          not MatchText(Caption.Extension, ['vtt', 'srt']) then Continue;
        if not ReadHeaders(Sub, Agent, Referrer, Caption.UserAgent, Caption.Referrer) then Continue;
        Captions.Add(Caption);
      end;
    Catalog.Formats := Streams.ToArray; Catalog.Chapters := ChapterList.ToArray;
    Catalog.Captions := Captions.ToArray;
    if not InvalidPreview and not Catalog.IsLive and not Catalog.IsUpcoming then
      Catalog.Previews := ReadPreviewTracks(PreviewText, Agent, Referrer, Catalog.StableID, Catalog.DurationMS);
    ErrorText := ''; Result := True;
  finally
    Info.Free; Formats.Free; Chapters.Free; Subs.Free; FormatIDs.Free;
    Rows.Free; Streams.Free; ChapterList.Free; Captions.Free;
    if not Result then Catalog := Default(TPlatformMediaCatalog);
  end;
end;

function PlatformHLSHighFPS(const Stream: TPlatformStream): Boolean;
begin
  Result := Stream.HasVideo and (Stream.FPS > 30) and StartsText('m3u8', Stream.Protocol);
end;

function CodecAllowed(const Stream: TPlatformStream; const Policy: TPlatformPlaybackPolicy): Boolean;
begin
  Result := True;
  if not Stream.HasVideo then Exit;
  if (Stream.Height > EnsureRange(Policy.MaxHeight, 144, 2160)) or
    ((Policy.MaxFPS > 0) and (Stream.FPS > Policy.MaxFPS)) or
    ((Policy.MaxBitrateKbps > 0) and (Stream.BitrateKbps > Policy.MaxBitrateKbps)) then Exit(False);
  if (Stream.DynamicRange <> '') and (Stream.DynamicRange <> 'SDR') and not Policy.AllowHDR then Exit(False);
  if StartsText('av01', Stream.VideoCodec) or StartsText('av1', Stream.VideoCodec) then Exit(Policy.AllowAV1);
  if StartsText('vp9', Stream.VideoCodec) or StartsText('vp09', Stream.VideoCodec) then Exit(Policy.AllowVP9);
  if StartsText('hev', Stream.VideoCodec) or StartsText('hvc', Stream.VideoCodec) or
    StartsText('hevc', Stream.VideoCodec) then Exit(Policy.AllowHEVC);
  Result := StartsText('avc', Stream.VideoCodec) or StartsText('h264', Stream.VideoCodec) or
    StartsText('vp8', Stream.VideoCodec) or StartsText('vp08', Stream.VideoCodec) or
    StartsText('mpeg4', Stream.VideoCodec);
end;

function HeadersCompatible(const Video, Audio: TPlatformStream): Boolean;
begin
  // Both inputs may be on separate provider CDNs, but the caller's shared media
  // options must mean the same thing for each. Auth/cookie/origin were rejected.
  Result := (Video.UserAgent = Audio.UserAgent) and (Video.Referrer = Audio.Referrer);
end;

function AudioScore(const Stream: TPlatformStream): Int64;
begin
  Result := Stream.BitrateKbps;
  if (Stream.Extension = 'm4a') or StartsText('mp4a', Stream.AudioCodec) then Inc(Result, 1000000);
end;

function VideoScore(const Stream: TPlatformStream; const Policy: TPlatformPlaybackPolicy): Int64;
begin
  Result := Int64(Stream.Height) * 100000000 + Int64(Stream.FPS) * 1000000 + Stream.BitrateKbps;
  // Resolution wins; AVC preference chooses among equivalent qualities.
  if Policy.PreferAVC and (StartsText('avc', Stream.VideoCodec) or StartsText('h264', Stream.VideoCodec)) then
    Inc(Result, 100000);
  if Stream.HasAudio then Inc(Result, 1000);
  // Owner decision (G069): LibVLC 3 intermittently renders no picture for
  // high-frame-rate HLS renditions; a direct/DASH rendition of the same
  // height and frame rate wins. HLS stays the fallback when it is the only one.
  if PlatformHLSHighFPS(Stream) then Dec(Result, 500000);
  // Owner report 2026-12-09: 1080p/25 fps HLS also intermittently showed no
  // picture (audio card instead of video) or a late first frame. A direct/DASH
  // rendition of the same height now always wins; HLS stays the fallback
  // (live streams, or when it is the only rendition).
  if Stream.HasVideo and StartsText('m3u8', Stream.Protocol) then Dec(Result, 400000);
end;

function SelectPlatformStreams(const Catalog: TPlatformMediaCatalog;
  const Policy: TPlatformPlaybackPolicy; out Video, Audio: TPlatformStream;
  out ErrorText: string): Boolean;
var Best: Int64; CandidateAudio: TPlatformStream; AudioFound: Boolean;
begin
  Video := Default(TPlatformStream); Audio := Default(TPlatformStream); Result := False;
  ErrorText := 'No available rendition satisfies the selected quality and codec limits.';
  if Catalog.IsUpcoming then begin ErrorText := 'This live stream has not started.'; Exit; end;
  Best := -1;
  for var Stream in Catalog.Formats do
  begin
    if Stream.HasDRM or not ValidPlatformHTTPURL(Stream.URL) then Continue;
    if (Policy.FormatID <> '') and (Stream.FormatID <> Policy.FormatID) then Continue;
    if Policy.AudioOnly then
    begin
      if Stream.HasAudio and not Stream.HasVideo and
        ((Policy.MaxBitrateKbps <= 0) or ((Stream.BitrateKbps > 0) and (Stream.BitrateKbps <= Policy.MaxBitrateKbps))) and
        (AudioScore(Stream) > Best) then
      begin Video := Stream; Best := AudioScore(Stream); Result := True; end;
      Continue;
    end;
    if not Stream.HasVideo or not CodecAllowed(Stream, Policy) then Continue;
    CandidateAudio := Default(TPlatformStream); AudioFound := Stream.HasAudio;
    if not AudioFound and Policy.AllowSeparate then
      for var Sound in Catalog.Formats do
        if Sound.HasAudio and not Sound.HasVideo and not Sound.HasDRM and ValidPlatformHTTPURL(Sound.URL) and
          HeadersCompatible(Stream, Sound) and
          ((Policy.MaxBitrateKbps <= 0) or
           ((Stream.BitrateKbps > 0) and (Sound.BitrateKbps > 0) and
            (Stream.BitrateKbps + Sound.BitrateKbps <= Policy.MaxBitrateKbps))) and
          ((CandidateAudio.URL = '') or (AudioScore(Sound) > AudioScore(CandidateAudio))) then
        begin CandidateAudio := Sound; AudioFound := True; end;
    if not AudioFound then Continue;
    var Score := VideoScore(Stream, Policy);
    if Score > Best then
    begin Video := Stream; Audio := CandidateAudio; Best := Score; Result := True; end;
  end;
  if Result then ErrorText := '';
end;

function TryLighterPlatformPolicy(const Formats: TArray<TPlatformStream>;
  const CurrentPolicy: TPlatformPlaybackPolicy; CurrentHeight, CurrentFPS: Integer;
  out Policy: TPlatformPlaybackPolicy): Boolean;
var Catalog: TPlatformMediaCatalog; Candidate: TPlatformPlaybackPolicy;
  Video, Audio: TPlatformStream; ErrorText: string; Best, Score: Int64;
begin
  Result := False; Policy := CurrentPolicy;
  if CurrentPolicy.AudioOnly or (CurrentHeight < 1) or (Length(Formats) > MaxFormats) then Exit;
  Catalog := Default(TPlatformMediaCatalog); Catalog.Formats := Formats;
  Best := -1;
  for var Stream in Formats do
  begin
    if not Stream.HasVideo or Stream.HasDRM or (Stream.Height < 1) or
      (Stream.Height > CurrentHeight) then Continue;
    Candidate := CurrentPolicy;
    Candidate.FormatID := ''; // an exact 4K selection is not an Auto preference
    Candidate.MaxHeight := Stream.Height;
    if (CurrentPolicy.MaxHeight > 0) and (Candidate.MaxHeight > CurrentPolicy.MaxHeight) then Continue;
    if (CurrentFPS > 0) and ((Candidate.MaxFPS = 0) or (Candidate.MaxFPS > CurrentFPS)) then
      Candidate.MaxFPS := CurrentFPS;
    if (Stream.FPS > 0) and ((Candidate.MaxFPS = 0) or (Stream.FPS < Candidate.MaxFPS)) then
      Candidate.MaxFPS := Stream.FPS;
    if not SelectPlatformStreams(Catalog, Candidate, Video, Audio, ErrorText) then Continue;
    // Lower resolution is real source selection, not merely a smaller output window.
    if not ((Video.Height < CurrentHeight) or
      ((Video.Height = CurrentHeight) and (CurrentFPS > 0) and
       (Video.FPS > 0) and (Video.FPS < CurrentFPS))) then Continue;
    Score := VideoScore(Video, Candidate);
    if Score <= Best then Continue;
    Best := Score; Policy := Candidate; Result := True;
  end;
end;

function ParsePlatformPlaylist(const Output, OriginalURL: string; StartIndex, PageSize: Integer;
  out Page: TPlatformPlaylistPage; out ErrorText: string): Boolean;
var Rows: TStringList; Items: TList<TPlatformPlaylistEntry>; Seen: Integer;
  Value: TJSONValue;
begin
  Result := False; Page := Default(TPlatformPlaylistPage);
  ErrorText := 'The playlist response is invalid.';
  if (Length(Output) > MaxOutputCharacters) or not PlatformSupportedSiteURL(OriginalURL) or
    (StartIndex < 1) or (StartIndex > 100000) or (PageSize < 1) or (PageSize > 50) then Exit;
  Rows := TStringList.Create; Items := TList<TPlatformPlaylistEntry>.Create;
  try
    Rows.Text := Output; Seen := 0;
    for var Row in Rows do
      if JsonRow(Row, 'VLC_ENTRY:', Value) then
      try
        Inc(Seen); if Seen > PageSize + 1 then Exit;
        if not (Value is TJSONObject) then Exit;
        if Seen > PageSize then Continue; // one look-ahead proves another page
        var Data := TJSONObject(Value); var Entry := Default(TPlatformPlaylistEntry);
        Entry.ID := TextValue(Data, 'id'); Entry.Title := CleanText(TextValue(Data, 'title'), 4096);
        Entry.URL := TextValue(Data, 'webpage_url');
        if not PlatformSupportedSiteURL(Entry.URL) then Entry.URL := TextValue(Data, 'url');
        if not PlatformSupportedSiteURL(Entry.URL) then Continue;
        Entry.Index := StartIndex + Seen - 1;
        Entry.DurationMS := Trunc(NumberValue(Data, 'duration', 31536000) * 1000);
        Items.Add(Entry);
      finally Value.Free; end;
    Page.OriginalURL := OriginalURL; Page.StartIndex := StartIndex;
    Page.NextIndex := StartIndex + PageSize; Page.HasMore := Seen > PageSize;
    Page.Entries := Items.ToArray; Result := True; ErrorText := '';
  finally
    Rows.Free; Items.Free;
    if not Result then Page := Default(TPlatformPlaylistPage);
  end;
end;

function PlatformURLExpiry(const URL: string): Int64;
begin
  Result := 0;
  if not ValidPlatformHTTPURL(URL) then Exit;
  try
    var Query := TURI.Create(URL).Query;
    if Query.StartsWith('?') then Delete(Query, 1, 1);
    for var Pair in Query.Split(['&']) do
    begin
      var P := Pos('=', Pair); if P <= 0 then Continue;
      if not SameText(Copy(Pair, 1, P - 1), 'expire') and
        not SameText(Copy(Pair, 1, P - 1), 'expires') then Continue;
      var Number: Int64;
      if TryStrToInt64(Copy(Pair, P + 1, MaxInt), Number) and
        (Number >= 946684800) and (Number <= 7258118400) then
        if (Result = 0) or (Number < Result) then Result := Number;
    end;
  except Result := 0; end;
end;

end.
