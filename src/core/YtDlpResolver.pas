unit YtDlpResolver;

interface

uses System.SysUtils, PlatformMediaCatalog, SeekPreviewModel;

type
  TPlatformResolvedMedia = record
    URL, Title, UserAgent, Referrer, Protocol, Extension: string;
    OriginalURL, StableID, FormatID, AudioURL, AudioUserAgent, AudioReferrer,
      AudioProtocol, AudioExtension: string;
    Cookie: string; // TikTok media CDN only; carried by the local bridge, never by VLC options
    Height, FPS: Integer;
    DurationMS, ExpiresUTC: Int64;
    IsLive, IsSeekable, AudioOnly: Boolean;
    Formats: TArray<TPlatformStream>;
    Chapters: TArray<TPlatformChapter>;
    Captions: TArray<TPlatformCaption>;
    Previews: TArray<TSeekPreviewTrack>;
    function CanSaveDirectMP4: Boolean;
  end;
  TPlatformPlaybackComplete = reference to procedure(const Media: TPlatformResolvedMedia;
    const ErrorMsg: string; Success: Boolean);
  TPlatformCatalogComplete = reference to procedure(const Catalog: TPlatformMediaCatalog;
    const ErrorMsg: string; Success: Boolean);
  TPlatformPlaylistComplete = reference to procedure(const Page: TPlatformPlaylistPage;
    const ErrorMsg: string; Success: Boolean);
  TPlatformCaptionComplete = reference to procedure(const Path, ErrorMsg: string; Success: Boolean);
  TYtDlpComplete = reference to procedure(const DirectUrl, VideoTitle, UserAgent, ErrorMsg: string; Success: Boolean);
  TYtDlpResolver = class
  public
    class function IsSupportedSiteUrl(const AUrl: string): Boolean;
    class function FindYtDlpBinary: string;
    class function EnsureYtDlpBinary(out ErrorMsg: string): string;
    class procedure ResolveAsync(const AUrl: string; OnComplete: TYtDlpComplete;
      UseBackupRuntime: Boolean = False);
    class procedure ResolvePlaybackAsync(const AUrl: string; OnComplete: TPlatformPlaybackComplete); overload;
    class procedure ResolvePlaybackAsync(const AUrl: string; const Policy: TPlatformPlaybackPolicy;
      OnComplete: TPlatformPlaybackComplete); overload;
    class procedure InspectAsync(const AUrl: string; const Policy: TPlatformPlaybackPolicy;
      OnComplete: TPlatformCatalogComplete);
    class procedure PlaylistPageAsync(const AUrl: string; StartIndex, PageSize: Integer;
      OnComplete: TPlatformPlaylistComplete);
    class procedure RefreshPlaybackAsync(const Previous: TPlatformResolvedMedia;
      const Policy: TPlatformPlaybackPolicy; OnComplete: TPlatformPlaybackComplete);
    class procedure DownloadCaptionAsync(const Media: TPlatformResolvedMedia; CaptionIndex: Integer;
      OnComplete: TPlatformCaptionComplete);
    class procedure CancelPending;
    // Resolve the next queue item in the background (own thread, never cancels
    // or is cancelled by the interactive request). TakePrefetched hands it over
    // once if URL and policy match and the stream links are still fresh.
    class procedure PrefetchPlayback(const AUrl: string; const Policy: TPlatformPlaybackPolicy);
    class function TakePrefetched(const AUrl: string; const Policy: TPlatformPlaybackPolicy;
      out Media: TPlatformResolvedMedia): Boolean;
    class function Shutdown(TimeoutMS: Cardinal = 1500): Boolean;
  end;

function ParsePlatformResult(const Output: string; out DirectURL, Title, Agent: string): Boolean;
function ParsePlatformMediaResult(const Output: string; out Media: TPlatformResolvedMedia): Boolean;
function BuildPlatformCatalogArguments(const JavaScript, URL: string;
  const Policy: TPlatformPlaybackPolicy): TArray<string>;
function BuildPlatformPlaylistArguments(const JavaScript, URL: string;
  StartIndex, PageSize: Integer): TArray<string>;

var
  // Main-thread callback: percentage of a component download in progress.
  PlatformRuntimeNotice: TProc<Integer> = nil;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.JSON, System.Net.URLClient,
  System.Net.HttpClient, System.IOUtils, System.StrUtils, System.Math, System.Hash, System.DateUtils, System.RegularExpressions,
  PlatformMediaRuntime, PlatformProcess, PlayerPaths, HTTPReceiveAdapter, SubtitleTextIO;

type
  ICaptionFileOwner = interface
    ['{846E3BE7-41A1-44DB-91AD-0C769162C791}']
    procedure Transfer;
  end;
  TCaptionFileOwner = class(TInterfacedObject, ICaptionFileOwner)
  private
    FPath: string;
  public
    constructor Create(const Path: string);
    destructor Destroy; override;
    procedure Transfer;
  end;
  TResolveKind = (rkPlayback, rkInspect, rkPlaylist, rkCaption);
  TResolveRequest = record
    Generation: UInt64;
    Prefetch: Boolean;
    Kind: TResolveKind;
    URL, ExpectedStableID: string;
    Policy: TPlatformPlaybackPolicy;
    StartIndex, PageSize: Integer;
    Caption: TPlatformCaption;
    Complete: TYtDlpComplete;
    MediaComplete: TPlatformPlaybackComplete;
    CatalogComplete: TPlatformCatalogComplete;
    PlaylistComplete: TPlatformPlaylistComplete;
    CaptionComplete: TPlatformCaptionComplete;
  end;
  TPlatformWorker = class(TThread)
  private
    FStarted: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create;
    procedure StartWorker;
  end;
  TCaptionStream = class(TMemoryStream)
  private
    FCancel: TFunc<Boolean>;
    FDeadline: UInt64;
  public
    constructor Create(const Cancel: TFunc<Boolean>);
    procedure Check;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    procedure SetSize(const NewSize: Int64); override;
  end;

var
  Lock: TCriticalSection;
  Wake: TEvent;
  Worker: TPlatformWorker;
  Pending: TResolveRequest;
  Generation: UInt64;
  Stopping: Boolean;
  PrefetchGeneration: UInt64;
  PrefetchRunning: Integer;
  PrefetchURL, PrefetchKey: string;
  PrefetchMedia: TPlatformResolvedMedia;
  PrefetchReady: Boolean;
  PrefetchTick: UInt64;

constructor TCaptionFileOwner.Create(const Path: string);
begin inherited Create; FPath := Path; end;
destructor TCaptionFileOwner.Destroy;
begin
  if FPath <> '' then System.SysUtils.DeleteFile(FPath);
  inherited;
end;
procedure TCaptionFileOwner.Transfer;
begin FPath := ''; end;

function Cancelled(Ticket: UInt64): Boolean;
begin
  Lock.Acquire;
  try Result := Stopping or (Ticket <> Generation);
  finally Lock.Release; end;
end;

function NormalizePlatformURL(const URL: string): string;
// vimeo.com/<id> pages need a login in current yt-dlp; the public player page
// of the same video does not.
begin
  Result := URL;
  var M := TRegEx.Match(URL, '\Ahttps?://(?:www\.)?vimeo\.com/([0-9]{4,12})(?:[/?#].*)?\z', [roIgnoreCase]);
  if M.Success then Result := 'https://player.vimeo.com/video/' + M.Groups[1].Value;
end;

function RequestCancelled(const Request: TResolveRequest): Boolean;
begin
  if not Request.Prefetch then Exit(Cancelled(Request.Generation));
  Lock.Acquire;
  try Result := Stopping or (Request.Generation <> PrefetchGeneration);
  finally Lock.Release; end;
end;

function PolicyKey(const Policy: TPlatformPlaybackPolicy): string;
begin
  Result := Format('%d|%d|%d|%s|%s|%s|%s|%s|%s|%s|%s|%s', [Policy.MaxHeight, Policy.MaxFPS,
    Policy.MaxBitrateKbps, BoolToStr(Policy.AudioOnly), BoolToStr(Policy.AllowSeparate),
    BoolToStr(Policy.PreferAVC), BoolToStr(Policy.AllowVP9), BoolToStr(Policy.AllowAV1),
    BoolToStr(Policy.AllowHEVC), BoolToStr(Policy.AllowHDR), Policy.FormatID, Policy.CaptionLanguages]);
end;

function TPlatformResolvedMedia.CanSaveDirectMP4: Boolean;
begin
  Result := ((Protocol = 'http') or (Protocol = 'https')) and (Extension = 'mp4') and
    ValidPlatformHTTPURL(URL) and (AudioURL = '') and not IsLive and not AudioOnly;
end;

function ParsePlatformMediaResult(const Output: string; out Media: TPlatformResolvedMedia): Boolean;
var Values, HeaderValue: TJSONValue; Rows: TStringList; Seen: Boolean;
begin
  // Source-compatible legacy JSON contract; Engine 2 uses the catalog parser.
  Result := False; Media := Default(TPlatformResolvedMedia); Seen := False;
  if Length(Output) > 1024 * 1024 then Exit;
  Rows := TStringList.Create;
  try
    Rows.Text := Output;
    for var Row in Rows do
    begin
      if not Row.StartsWith('VLC_DATA:') then Continue;
      if Seen then Exit(False);
      Seen := True;
      Values := TJSONObject.ParseJSONValue(Copy(Row, 10, MaxInt));
      try
        if not (Values is TJSONObject) then Exit;
        var Data := TJSONObject(Values);
        if not Data.TryGetValue<string>('url', Media.URL) or not ValidPlatformHTTPURL(Media.URL) then Exit;
        Data.TryGetValue<string>('title', Media.Title);
        Data.TryGetValue<string>('protocol', Media.Protocol);
        Data.TryGetValue<string>('ext', Media.Extension);
        Media.Protocol := LowerCase(Media.Protocol); Media.Extension := LowerCase(Media.Extension);
        if (Length(Media.Protocol) > 64) or (Length(Media.Extension) > 16) then Exit;
        if Length(Media.Title) > 4096 then Media.Title := Copy(Media.Title, 1, 4096);
        for var I := 1 to Length(Media.Title) do
          if (Media.Title[I] < ' ') or (Media.Title[I] = #127) then Media.Title[I] := ' ';
        HeaderValue := Data.GetValue('http_headers');
        if HeaderValue <> nil then
        begin
          if not (HeaderValue is TJSONObject) then Exit;
          TJSONObject(HeaderValue).TryGetValue<string>('User-Agent', Media.UserAgent);
          TJSONObject(HeaderValue).TryGetValue<string>('Referer', Media.Referrer);
        end;
        if not SafePlatformHeader(Media.UserAgent) or not SafePlatformHeader(Media.Referrer) then Exit;
        if (Media.Referrer <> '') and not ValidPlatformHTTPURL(Media.Referrer) then Exit;
      finally Values.Free; end;
    end;
    Result := Seen and (Media.URL <> '');
  finally
    Rows.Free;
    if not Result then Media := Default(TPlatformResolvedMedia);
  end;
end;

function ParsePlatformResult(const Output: string; out DirectURL, Title, Agent: string): Boolean;
var Media: TPlatformResolvedMedia;
begin
  Result := ParsePlatformMediaResult(Output, Media);
  DirectURL := Media.URL; Title := Media.Title; Agent := Media.UserAgent;
end;

class function TYtDlpResolver.IsSupportedSiteUrl(const AUrl: string): Boolean;
begin Result := PlatformSupportedSiteURL(AUrl); end;

class function TYtDlpResolver.FindYtDlpBinary: string;
begin Result := FindVerifiedPlatformResolver; end;

class function TYtDlpResolver.EnsureYtDlpBinary(out ErrorMsg: string): string;
var JavaScript: string;
begin Result := ''; EnsurePlatformRuntime(nil, nil, Result, JavaScript, ErrorMsg); end;

function BaseArguments(const JavaScript: string): TArray<string>;
begin
  Result := ['--ignore-config', '--no-plugin-dirs', '--no-update',
    '--no-remote-components', '--no-js-runtimes', '--js-runtimes', 'quickjs:' + JavaScript,
    '--no-cache-dir', '--skip-download', '--simulate', '--no-progress', '--no-color',
    '--no-warnings', '--socket-timeout', '8', '--retries', '1', '--extractor-retries', '1',
    '--no-wait-for-video', '--no-mark-watched'];
end;

function BuildPlatformCatalogArguments(const JavaScript, URL: string;
  const Policy: TPlatformPlaybackPolicy): TArray<string>;
begin
  // Core fields and optional storyboard projections have separate bounded rows.
  // The pinned yt-dlp sorter places image-only formats before audio/video;
  // only eight candidates and 256 sheet references per candidate are projected.
  // JSON precision caps the optional row; a truncated row is safely ignored.
  // --simulate prevents subtitle/media files and postprocessors from running.
  Result := BaseArguments(JavaScript) + ['--no-playlist', '--write-subs', '--write-auto-subs',
    '--sub-langs', NormalizedCaptionLanguages(Policy.CaptionLanguages), '--sub-format', 'vtt/srt',
    '--print', 'VLC_INFO:%(.{id,extractor_key,webpage_url,title,duration,is_live,live_status,http_headers})j',
    '--print', 'VLC_FORMATS:%(formats.-256:.{format_id,url,ext,protocol,vcodec,acodec,width,height,fps,tbr,dynamic_range,has_drm,http_headers,cookies})j',
    '--print', 'VLC_CHAPTERS:%(chapters.:512.{title,start_time,end_time})j',
    '--print', 'VLC_SUBS:%(requested_subtitles)j',
    '--print', 'VLC_PREVIEWS:%(formats.:8.{format_id,protocol,width,height,fps,rows,columns,has_drm,http_headers,fragments.:256.url,fragments.:256.duration}).196608j', '--', URL];
end;

function BuildPlatformPlaylistArguments(const JavaScript, URL: string;
  StartIndex, PageSize: Integer): TArray<string>;
begin
  if (StartIndex < 1) or (StartIndex > 100000) or (PageSize < 1) or (PageSize > 50) then
    raise EArgumentException.Create('Playlist page is outside its supported range.');
  Result := BaseArguments(JavaScript) + ['--flat-playlist', '--lazy-playlist', '--yes-playlist',
    '--playlist-items', IntToStr(StartIndex) + ':' + IntToStr(StartIndex + PageSize),
    '--print', 'VLC_ENTRY:%(.{id,webpage_url,url,title,duration,playlist_index})j', '--', URL];
end;

constructor TPlatformWorker.Create;
begin inherited Create(True); FreeOnTerminate := False; end;
procedure TPlatformWorker.StartWorker;
begin Start; FStarted := True; end;

procedure PublishResult(const Request: TResolveRequest; const Media: TPlatformResolvedMedia;
  const Catalog: TPlatformMediaCatalog; const Page: TPlatformPlaylistPage;
  const CaptionPath, ErrorText: string; Success: Boolean; Thread: TThread);
begin
  // The queued closure owns a downloaded file until the current UI accepts it.
  // Cancellation and RemoveQueuedEvents also release it without orphan files.
  var CaptionOwner: ICaptionFileOwner;
  if (Request.Kind = rkCaption) and (CaptionPath <> '') then
    CaptionOwner := TCaptionFileOwner.Create(CaptionPath);
  if Request.Prefetch then
  begin
    Lock.Acquire;
    try
      if not Stopping and (Request.Generation = PrefetchGeneration) and Success then
      begin
        PrefetchMedia := Media; PrefetchReady := True; PrefetchTick := GetTickCount64;
      end;
    finally Lock.Release; end;
    Exit;
  end;
  if Cancelled(Request.Generation) then Exit;
  // A record copy retains all callback/array/string lifetimes through UI dispatch.
  var Owner := Request; var ResolvedMedia := Media; var ResolvedCatalog := Catalog;
  var ResolvedPage := Page; var ResolvedPath := CaptionPath;
  var ResolvedError := ErrorText; var ResolvedSuccess := Success;
  TThread.Queue(Thread,
    procedure
    begin
      if Cancelled(Owner.Generation) then Exit;
      case Owner.Kind of
        rkInspect: if Assigned(Owner.CatalogComplete) then
          Owner.CatalogComplete(ResolvedCatalog, ResolvedError, ResolvedSuccess);
        rkPlaylist: if Assigned(Owner.PlaylistComplete) then
          Owner.PlaylistComplete(ResolvedPage, ResolvedError, ResolvedSuccess);
        rkCaption: if Assigned(Owner.CaptionComplete) then
          begin
            Owner.CaptionComplete(ResolvedPath, ResolvedError, ResolvedSuccess);
            if ResolvedSuccess and (CaptionOwner <> nil) then CaptionOwner.Transfer;
          end;
        rkPlayback:
          if Assigned(Owner.MediaComplete) then Owner.MediaComplete(ResolvedMedia, ResolvedError, ResolvedSuccess)
          else if Assigned(Owner.Complete) then
            Owner.Complete(ResolvedMedia.URL, ResolvedMedia.Title, ResolvedMedia.UserAgent,
              ResolvedError, ResolvedSuccess);
      end;
    end);
end;

constructor TCaptionStream.Create(const Cancel: TFunc<Boolean>);
begin inherited Create; FCancel := Cancel; FDeadline := GetTickCount64 + 20000; end;
procedure TCaptionStream.Check;
begin
  if Assigned(FCancel) and FCancel() then raise EAbort.Create('Caption request cancelled.');
  if GetTickCount64 >= FDeadline then raise Exception.Create('Caption request timed out.');
end;
function TCaptionStream.Write(const Buffer; Count: LongInt): LongInt;
begin
  Check;
  if (Count < 0) or (Size > 2 * 1024 * 1024 - Count) then
    raise EStreamError.Create('Caption response is too large.');
  Result := inherited Write(Buffer, Count);
end;

procedure TCaptionStream.SetSize(const NewSize: Int64);
begin
  Check;
  if (NewSize < 0) or (NewSize > 2 * 1024 * 1024) then
    raise EStreamError.Create('Caption response is too large.');
  inherited SetSize(NewSize);
end;

function FetchCaption(const Request: TResolveRequest; const Cancel: TFunc<Boolean>;
  out Path, ErrorText: string): Boolean;
var HTTP: THTTPClient; Buffer: TCaptionStream; Receiver: THTTPReceiveAdapter; Temporary: string;
begin
  Result := False; Path := ''; Temporary := ''; ErrorText := '';
  if not Request.Caption.URL.StartsWith('https://', True) or
    not ValidPlatformHTTPURL(Request.Caption.URL) or
    not MatchText(Request.Caption.Extension, ['vtt', 'srt']) or
    not SafePlatformHeader(Request.Caption.UserAgent) or not SafePlatformHeader(Request.Caption.Referrer) then
  begin ErrorText := 'Invalid caption reference.'; Exit; end;
  HTTP := THTTPClient.Create; Buffer := nil; Receiver := nil;
  try
    try
      Buffer := TCaptionStream.Create(Cancel);
      HTTP.SecureProtocols := [THTTPSecureProtocol.TLS12];
      HTTP.ConnectionTimeout := 3000; HTTP.ResponseTimeout := 5000;
      HTTP.HandleRedirects := False;
      if Request.Caption.UserAgent <> '' then HTTP.UserAgent := Request.Caption.UserAgent;
      if Request.Caption.Referrer <> '' then HTTP.CustomHeaders['Referer'] := Request.Caption.Referrer;
      Receiver := THTTPReceiveAdapter.Create(
        procedure(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean)
        begin
          try Buffer.Check; except Abort := True; end;
          Abort := Abort or (ReadCount > 2 * 1024 * 1024) or (ContentLength > 2 * 1024 * 1024);
        end);
      HTTP.OnReceiveData := Receiver.Receive;
      var Response := HTTP.Get(Request.Caption.URL, Buffer);
      Buffer.Check;
      if Response.StatusCode <> 200 then raise Exception.Create('Caption provider returned an HTTP error.');
      if Buffer.Size < 5 then raise Exception.Create('Caption provider returned an empty file.');
      var Bytes: TBytes; SetLength(Bytes, Integer(Buffer.Size));
      Move(Buffer.Memory^, Bytes[0], Length(Bytes));
      var Text := DecodeSubtitleText(Bytes);
      // HTML/JSON errors must never become a subtitle track. Both formats use
      // textual timestamps; WebVTT additionally has its mandatory signature.
      if not Text.Contains('-->') or
        ((Request.Caption.Extension = 'vtt') and not Text.TrimLeft.StartsWith('WEBVTT')) or
        Text.TrimLeft.StartsWith('<') or Text.Contains(#0) then
        raise Exception.Create('The caption response is not a supported subtitle document.');
      var Cues: TArray<TSubtitleCue>;
      if Request.Caption.Extension = 'vtt' then Cues := ParseWebVTTCues(Text)
      else Cues := ParseSRTCues(Text);
      if Length(Cues) = 0 then raise Exception.Create('The caption response contains no valid timed cues.');
      Text := SRTCuesText(Cues);
      var Folder := PlayerCachePath('platform-captions');
      TDirectory.CreateDirectory(Folder);
      var Key := THashSHA2.GetHashString(Request.ExpectedStableID + #0 + Request.Caption.Language + #0 + Request.Caption.URL);
      // A unique consumer file cannot overwrite a subtitle still used by a
      // different player window/process. The accepted caller owns its cleanup.
      Path := TPath.Combine(Folder, Key + '.' + TGUID.NewGuid.ToString + '.srt');
      Temporary := Path + '.' + TGUID.NewGuid.ToString + '.tmp';
      Bytes := TEncoding.UTF8.GetBytes(Text);
      Buffer.Clear;
      if Length(Bytes) > 0 then Buffer.WriteBuffer(Bytes[0], Length(Bytes));
      Buffer.SaveToFile(Temporary); Buffer.Check;
      if not MoveFileEx(PChar(Temporary), PChar(Path), MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
      Temporary := ''; Result := True;
      // Work is bounded: inspect at most 128 existing entries, keep seven days.
      var Search: TSearchRec; var Count := 0;
      if FindFirst(TPath.Combine(Folder, '*'), faAnyFile, Search) = 0 then
      try
        repeat
          Inc(Count);
          if (Search.Attr and faDirectory = 0) and (Search.TimeStamp < Now - 7) and
            (Search.Name <> ExtractFileName(Path)) then
            System.SysUtils.DeleteFile(TPath.Combine(Folder, Search.Name));
        until (Count >= 128) or (FindNext(Search) <> 0);
      finally System.SysUtils.FindClose(Search); end;
    except on E: Exception do
      begin
        Result := False; ErrorText := E.Message;
        if Path <> '' then System.SysUtils.DeleteFile(Path);
        Path := '';
      end;
    end;
  finally
    HTTP.OnReceiveData := nil; HTTP.Free; Receiver.Free; Buffer.Free;
    if Temporary <> '' then System.SysUtils.DeleteFile(Temporary);
  end;
end;

procedure ResolveOne(const Request: TResolveRequest; Thread: TThread);
var Exe, JavaScript, Output, ErrorText, CaptionPath: string;
  Media: TPlatformResolvedMedia; Catalog: TPlatformMediaCatalog; Page: TPlatformPlaylistPage;
  ExitCode: Cardinal; Good: Boolean; Cancel: TFunc<Boolean>; Arguments: TArray<string>;
  Video, Audio: TPlatformStream;
begin
  Good := False; Media := Default(TPlatformResolvedMedia); Catalog := Default(TPlatformMediaCatalog);
  Page := Default(TPlatformPlaylistPage); CaptionPath := '';
  Cancel := function: Boolean begin Result := RequestCancelled(Request); end;
  try
    if Request.Kind = rkCaption then Good := FetchCaption(Request, Cancel, CaptionPath, ErrorText)
    else if EnsurePlatformRuntime(Cancel,
      // Called only while components are being downloaded (first use).
      procedure(const MessageText: string; Percent: Integer)
      begin
        TThread.Queue(nil, procedure
          begin
            if Assigned(PlatformRuntimeNotice) then PlatformRuntimeNotice(Percent);
          end);
      end, Exe, JavaScript, ErrorText) then
    begin
      if Request.Kind = rkPlaylist then Arguments := BuildPlatformPlaylistArguments(JavaScript, Request.URL, Request.StartIndex, Request.PageSize)
      else Arguments := BuildPlatformCatalogArguments(JavaScript, Request.URL, Request.Policy);
      Good := RunPlatformProcess(Exe, Arguments, TPath.GetDirectoryName(Exe), 60000,
        Cancel, Output, ErrorText, ExitCode);
      if Good then
      begin
        if Request.Kind = rkPlaylist then
          Good := ParsePlatformPlaylist(Output, Request.URL, Request.StartIndex, Request.PageSize, Page, ErrorText)
        else
        begin
          Good := ParsePlatformCatalog(Output, Request.URL, Catalog, ErrorText);
          if Good and (Request.ExpectedStableID <> '') and (Catalog.StableID <> Request.ExpectedStableID) then
          begin Good := False; ErrorText := 'The platform changed the requested content identity.'; end;
          if Good and (Request.Kind = rkPlayback) then
          begin
            Good := SelectPlatformStreams(Catalog, Request.Policy, Video, Audio, ErrorText);
            if Good then
            begin
              Media.URL := Video.URL; Media.Title := Catalog.Title;
              Media.UserAgent := Video.UserAgent; Media.Referrer := Video.Referrer;
              Media.Protocol := Video.Protocol; Media.Extension := Video.Extension;
              Media.AudioURL := Audio.URL; Media.AudioUserAgent := Audio.UserAgent;
              Media.AudioReferrer := Audio.Referrer; Media.AudioProtocol := Audio.Protocol;
              Media.Cookie := Video.Cookie;
              Media.AudioExtension := Audio.Extension; Media.FormatID := Video.FormatID;
              Media.OriginalURL := Request.URL; Media.StableID := Catalog.StableID;
              Media.Height := Video.Height; Media.FPS := Video.FPS; Media.DurationMS := Catalog.DurationMS;
              Media.IsLive := Catalog.IsLive; Media.IsSeekable := not Catalog.IsLive and (Catalog.DurationMS > 0);
              Media.AudioOnly := not Video.HasVideo;
              Media.Formats := Catalog.Formats; Media.Chapters := Catalog.Chapters; Media.Captions := Catalog.Captions;
              Media.Previews := Catalog.Previews;
              Media.ExpiresUTC := PlatformURLExpiry(Video.URL);
              var AudioExpiry := PlatformURLExpiry(Audio.URL);
              if (AudioExpiry > 0) and ((Media.ExpiresUTC = 0) or (AudioExpiry < Media.ExpiresUTC)) then
                Media.ExpiresUTC := AudioExpiry;
            end;
          end;
        end;
      end;
    end;
  except on E: Exception do begin Good := False; ErrorText := E.Message; end; end;
  if not Good then Media := Default(TPlatformResolvedMedia);
  PublishResult(Request, Media, Catalog, Page, CaptionPath, ErrorText, Good, Thread);
end;

procedure TPlatformWorker.Execute;
var Request: TResolveRequest;
begin
  repeat
    Wake.WaitFor(INFINITE);
    repeat
      Request := Default(TResolveRequest);
      Lock.Acquire;
      try
        if Stopping then Exit;
        Request := Pending; Pending := Default(TResolveRequest);
      finally Lock.Release; end;
      if Request.URL = '' then Break;
      ResolveOne(Request, Self);
      Request := Default(TResolveRequest);
    until False;
  until False;
end;

procedure QueuePlatformRequest(const Input: TResolveRequest);
var Request: TResolveRequest; Failure: string; Current: TPlatformWorker;
begin
  Failure := ''; Current := nil; Request := Input;
  if Request.Kind in [rkPlayback, rkInspect] then Request.URL := NormalizePlatformURL(Request.URL);
  Lock.Acquire;
  try
    Inc(Generation); Pending := Default(TResolveRequest);
    if Stopping then Exit;
    Request.Generation := Generation;
    if PlatformSupportedSiteURL(Request.URL) then
    begin
      var Host := LowerCase(TURI.Create(Request.URL).Host);
      if (Host = 'soundcloud.com') or Host.EndsWith('.soundcloud.com') then Request.Policy.AudioOnly := True;
    end;
    if not TYtDlpResolver.IsSupportedSiteUrl(Request.URL) then Failure := 'Unsupported platform URL'
    else if (Request.Kind = rkPlaylist) and ((Request.StartIndex < 1) or (Request.StartIndex > 100000) or
      (Request.PageSize < 1) or (Request.PageSize > 50)) then Failure := 'Invalid playlist page.'
    else if (Request.Kind = rkCaption) and (Request.ExpectedStableID = '') then Failure := 'No caption content identity.'
    else
    begin
      try
        if Worker = nil then
        begin
          Worker := TPlatformWorker.Create;
          try Worker.StartWorker;
          except FreeAndNil(Worker); raise; end;
        end;
        Pending := Request; Wake.SetEvent;
      except on E: Exception do Failure := E.Message; end;
    end;
    Current := Worker;
  finally Lock.Release; end;
  if Failure <> '' then PublishResult(Request, Default(TPlatformResolvedMedia), Default(TPlatformMediaCatalog),
    Default(TPlatformPlaylistPage), '', Failure, False, Current);
end;

class procedure TYtDlpResolver.ResolveAsync(const AUrl: string; OnComplete: TYtDlpComplete; UseBackupRuntime: Boolean);
var Request: TResolveRequest;
begin
  Request := Default(TResolveRequest); Request.URL := AUrl; Request.Complete := OnComplete;
  Request.Policy := DefaultPlatformPlaybackPolicy;
  // Old callback has one URL only: keep its contract combined, no silent loss of audio.
  Request.Policy.AllowSeparate := False;
  QueuePlatformRequest(Request);
end;

class procedure TYtDlpResolver.ResolvePlaybackAsync(const AUrl: string; OnComplete: TPlatformPlaybackComplete);
begin ResolvePlaybackAsync(AUrl, DefaultPlatformPlaybackPolicy, OnComplete); end;
class procedure TYtDlpResolver.ResolvePlaybackAsync(const AUrl: string; const Policy: TPlatformPlaybackPolicy;
  OnComplete: TPlatformPlaybackComplete);
var Request: TResolveRequest;
begin
  Request := Default(TResolveRequest); Request.URL := AUrl; Request.Policy := Policy;
  Request.MediaComplete := OnComplete; QueuePlatformRequest(Request);
end;
class procedure TYtDlpResolver.InspectAsync(const AUrl: string; const Policy: TPlatformPlaybackPolicy;
  OnComplete: TPlatformCatalogComplete);
var Request: TResolveRequest;
begin
  Request := Default(TResolveRequest); Request.Kind := rkInspect; Request.URL := AUrl;
  Request.Policy := Policy; Request.CatalogComplete := OnComplete; QueuePlatformRequest(Request);
end;
class procedure TYtDlpResolver.PlaylistPageAsync(const AUrl: string; StartIndex, PageSize: Integer;
  OnComplete: TPlatformPlaylistComplete);
var Request: TResolveRequest;
begin
  Request := Default(TResolveRequest); Request.Kind := rkPlaylist; Request.URL := AUrl;
  Request.StartIndex := StartIndex; Request.PageSize := PageSize;
  Request.PlaylistComplete := OnComplete; QueuePlatformRequest(Request);
end;
class procedure TYtDlpResolver.RefreshPlaybackAsync(const Previous: TPlatformResolvedMedia;
  const Policy: TPlatformPlaybackPolicy; OnComplete: TPlatformPlaybackComplete);
var Request: TResolveRequest;
begin
  Request := Default(TResolveRequest); Request.URL := Previous.OriginalURL;
  Request.ExpectedStableID := Previous.StableID; Request.Policy := Policy;
  Request.MediaComplete := OnComplete;
  if Request.ExpectedStableID = '' then Request.URL := ''; // refuse identity-free renewal
  QueuePlatformRequest(Request);
end;
class procedure TYtDlpResolver.DownloadCaptionAsync(const Media: TPlatformResolvedMedia; CaptionIndex: Integer;
  OnComplete: TPlatformCaptionComplete);
var Request: TResolveRequest;
begin
  Request := Default(TResolveRequest); Request.Kind := rkCaption; Request.URL := Media.OriginalURL;
  Request.ExpectedStableID := Media.StableID; Request.CaptionComplete := OnComplete;
  if (CaptionIndex >= 0) and (CaptionIndex < Length(Media.Captions)) then Request.Caption := Media.Captions[CaptionIndex]
  else Request.URL := '';
  QueuePlatformRequest(Request);
end;
class procedure TYtDlpResolver.CancelPending;
begin
  Lock.Acquire;
  try Inc(Generation); Pending := Default(TResolveRequest); Wake.SetEvent;
  finally Lock.Release; end;
end;
class procedure TYtDlpResolver.PrefetchPlayback(const AUrl: string; const Policy: TPlatformPlaybackPolicy);
var Request: TResolveRequest;
begin
  if not IsSupportedSiteUrl(AUrl) then Exit;
  Request := Default(TResolveRequest); Request.Kind := rkPlayback; Request.URL := NormalizePlatformURL(AUrl);
  Request.Policy := Policy; Request.Prefetch := True;
  var Host := LowerCase(TURI.Create(AUrl).Host);
  if (Host = 'soundcloud.com') or Host.EndsWith('.soundcloud.com') then Request.Policy.AudioOnly := True;
  Lock.Acquire;
  try
    if Stopping then Exit;
    if (PrefetchURL = AUrl) and (PrefetchKey = PolicyKey(Policy)) and
      (PrefetchReady or (PrefetchRunning > 0)) then Exit; // already done or under way
    Inc(PrefetchGeneration); Request.Generation := PrefetchGeneration;
    PrefetchURL := AUrl; PrefetchKey := PolicyKey(Policy);
    PrefetchReady := False; PrefetchMedia := Default(TPlatformResolvedMedia);
    Inc(PrefetchRunning);
  finally Lock.Release; end;
  var Job := Request;
  var T := TThread.CreateAnonymousThread(
    procedure
    begin
      try ResolveOne(Job, nil);
      finally Lock.Acquire; try Dec(PrefetchRunning); finally Lock.Release; end; end;
    end);
  T.FreeOnTerminate := True;
  T.Start;
end;

class function TYtDlpResolver.TakePrefetched(const AUrl: string; const Policy: TPlatformPlaybackPolicy;
  out Media: TPlatformResolvedMedia): Boolean;
begin
  Result := False; Media := Default(TPlatformResolvedMedia);
  Lock.Acquire;
  try
    if PrefetchReady and (PrefetchURL = AUrl) and (PrefetchKey = PolicyKey(Policy)) and
      (GetTickCount64 - PrefetchTick < 20 * 60 * 1000) then
    begin
      // never hand over links that expire within 10 minutes
      if (PrefetchMedia.ExpiresUTC = 0) or (PrefetchMedia.ExpiresUTC > DateTimeToUnix(Now, False) + 600) then
      begin Media := PrefetchMedia; Result := True; end;
    end;
    PrefetchReady := False; PrefetchURL := ''; PrefetchMedia := Default(TPlatformResolvedMedia);
  finally Lock.Release; end;
end;

class function TYtDlpResolver.Shutdown(TimeoutMS: Cardinal): Boolean;
var Current: TPlatformWorker;
begin
  Lock.Acquire;
  try
    Stopping := True; Inc(Generation); Inc(PrefetchGeneration); Pending := Default(TResolveRequest);
    Current := Worker; Wake.SetEvent;
  finally Lock.Release; end;
  // a prefetch stops its yt-dlp process on the next cancel poll
  var Until_ := GetTickCount64 + TimeoutMS;
  while GetTickCount64 < Until_ do
  begin
    Lock.Acquire; try if PrefetchRunning = 0 then Break; finally Lock.Release; end;
    Sleep(20);
  end;
  Result := (Current = nil) or not Current.FStarted;
  if not Result then Result := WaitForSingleObject(Current.Handle, TimeoutMS) = WAIT_OBJECT_0;
  if Result and (Current <> nil) then TThread.RemoveQueuedEvents(Current);
end;

initialization
  Lock := TCriticalSection.Create;
  Wake := TEvent.Create(nil, False, False, '');
finalization
  TYtDlpResolver.Shutdown(INFINITE);
  Worker.Free; Wake.Free; Lock.Free;
end.
