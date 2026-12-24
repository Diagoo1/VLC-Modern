unit PlaylistSource;

interface

uses System.SysUtils, System.Classes, IPTVCatalogSupport, ProgrammeGuide;

const
  IPTVCompatibilityCatalogLimit = 2000;
  // Stalker live TV is browsed as one list (like IPTVnator): load every
  // channel progressively; the bound only guards against runaway portals.
  IPTVStalkerLiveCatalogLimit = 100000;
  StalkerStreamUserAgent = 'Mozilla/5.0 (QtEmbedded; U; Linux; C) AppleWebKit/533.3 (KHTML, like Gecko) MAG200 stbapp ver: 2 rev: 250 Safari/533.3';

type
  TIPTVCatalogItem = record
    Name, Group, StreamURL, MediaKind, ProviderID, CategoryID, Artwork, TvgID: string;
    Rating: Double;
    RatingSource, ContainerExtension, Synopsis, SeriesKey: string;
    SeasonNumber, EpisodeNumber, TMDBID, Year: Integer;
    ArtworkCandidates: TArray<string>;
    PlaybackOptions: TArray<string>;
    Capabilities: TIPTVMediaCapabilities;
  end;

  TIPTVCatalogSyncResult = record
    Complete, Cancelled, Unsupported, NativeXtream: Boolean;
    Count: Int64;
    Error, GuideURL: string;
  end;

  ITypedCatalogRequest = interface
    ['{213550DA-A713-4901-AD88-F4D4E7D8BD41}']
    function HasTypedCatalog: Boolean;
    function CatalogItems: TArray<TIPTVCatalogItem>;
  end;

  ITypedCatalogDetails = interface
    ['{69907A2B-0245-4FE5-A0A8-4B963CE08498}']
    function GuideURL:string;
    function PartialCatalog:Boolean;
    function TotalCount:Int64;
    function NativeXtream:Boolean;
  end;

  IPlaylistRequest = interface
    ['{E356F148-516A-4DB2-A81C-FE8F70712D53}']
    function Finished: Boolean;
    function Content: string;
    function ErrorText: string;
    function Timings: string;
    procedure Execute;
  end;

function ProtectIPTVData(const Bytes:TBytes; Protect:Boolean; MaxBytes:Integer):TBytes;
procedure TrimCatalogCache(const Directory, Mask, KeepPath: string; Budget: Int64);
procedure ReadTypedPlaylist(const AContent: string; out GuideURL: string;
  const Publish: TProc<TIPTVCatalogItem>; const Base: string = '');
procedure ReadTypedPlaylistReader(Reader:TTextReader; out GuideURL:string;
  const Publish:TProc<TIPTVCatalogItem>; const Base:string = '';
  const Cancel:TFunc<Boolean> = nil);
procedure ReadTypedPlaylistStream(Stream:TStream; out GuideURL:string;
  const Publish:TProc<TIPTVCatalogItem>; const Base:string = '';
  const Cancel:TFunc<Boolean> = nil);
// Synchronous worker API. Batches are staged by the caller; commit a full
// snapshot only when Complete=True. Never call from the VCL message thread.
function SyncProviderCatalog(const Source,MAC,Section:string;
  const Publish:TProc<TArray<TIPTVCatalogItem>>;
  const Cancel:TFunc<Boolean> = nil; ForcePlaylist:Boolean = False):TIPTVCatalogSyncResult;
function IPTVCacheDirectory(const Name: string): string;
procedure LoadStalkerCountSummary(const Portal, MAC: string;
  const IsCurrent: TFunc<Boolean>; const OnCounts: TProc<string>);
// Fetches page one of each section in parallel and reports the provider's own
// js.total_items as "kind<TAB>*<TAB>total<TAB>0" lines, so the totals appear at
// once instead of after the catalogue is downloaded and counted.
procedure LoadStalkerSectionTotals(const Portal, MAC: string;
  const IsCurrent: TFunc<Boolean>; const OnCounts: TProc<string>);
function BuildStalkerCatalogQuery(const Kind, CategoryID: string; Page: Integer;
  const SearchTerm: string = ''): string;
function XtreamPublicationBatchSize(Offset: Integer): Integer;
function DownloadPlaylist(const URL: string; Refresh: Boolean = False): IPlaylistRequest;
procedure LoadXtreamSection(const URL: string; SectionIndex: Integer;
  const Complete: TProc<TArray<TIPTVCatalogItem>, Boolean>; Refresh: Boolean = False);
// Worker-only. Fresh archive EPG is checked for the exact channel/time and an
// affirmative archive marker before requesting an opaque portal playback link.
function ResolveStalkerArchiveURL(const Portal,MAC,ChannelID:string;
  StartUTC,EndUTC:Int64; const Cancel:TFunc<Boolean> = nil):string;
function ReadStalkerArchiveGuide(const Portal,MAC,ChannelID:string; DayUTC:Int64;
  const Cancel:TFunc<Boolean> = nil):string;
function ResolveStalkerURL(const Portal,MAC,Command:string;
  const Cancel:TFunc<Boolean> = nil):string;
function ResolveXtreamLiveURL(const Source,ProviderID:string;
  const Cancel:TFunc<Boolean> = nil):string;
function ResolveStoredXtreamLiveURL(const StoredURL,ProviderID:string;
  const Cancel:TFunc<Boolean> = nil):string;
// UI-callable: memory lookup and due reservation only. The heartbeat itself
// runs in the bounded provider pool and requires a live ownership guard.
procedure PulseStalkerPlayback(const Portal,MAC:string; const IsCurrent:TFunc<Boolean>);
function DownloadStalker(const Portal, MAC: string; const Command: string = ''; const Preview: TProc<string> = nil): IPlaylistRequest;
const StalkerCatalogTaskPrefix = 'provider:stalker-catalog:';
// Cancels every running or queued Stalker catalog download (not playback links).
procedure CancelStalkerCatalogDownloads;
procedure LoadStalkerOnDemand(const Portal, MAC: string; const OnCatalog: TProc<string>;
  const OnCategories: TProc<string, string>; const OnTotal: TProc<string, Integer>; const OnFinished: TProc<string, Boolean>; const IsCurrent: TFunc<Boolean>);
procedure LoadStalkerCategories(const Portal, MAC: string;
  const OnCategories: TProc<string, string>; const IsCurrent: TFunc<Boolean>);
procedure LoadStalkerCategoryItems(const Portal, MAC, PortalType, CategoryID, CategoryTitle: string;
  MaxPages: Integer; const OnCatalog: TProc<string>; const IsCurrent: TFunc<Boolean>; const OnFinished: TProc<Boolean> = nil);
type
  TStalkerPageResult = reference to procedure(Content: string; Success: Boolean;
    Rows, Total, RequestedPage: Integer);

procedure LoadStalkerPage(const Portal, MAC, Kind, CategoryID, CategoryTitle: string; Page: Integer;
  const IsCurrent: TFunc<Boolean>; const OnPage: TStalkerPageResult;
  const OnCached: TProc<string, Integer, Boolean> = nil; const ResolveProviderID: string = ''; const OnArtworkRefresh: TProc<string> = nil;
  const ResolveCategoryID: string = ''; const SearchTerm: string = '');
procedure LoadStalkerSeasons(const Portal, MAC, PortalType, TitleID: string;
  const OnResult: TProc<string>);

procedure LoadXtreamItemInfo(const URL, ProviderID: string; const OnResult: TProc<string, string, Int64>);
procedure LoadXtreamSeasons(const URL, TitleID: string; const OnResult: TProc<string>);
function ReadProviderGuide(const URL,Portal,MAC,ProviderID:string;FullSchedule:Boolean;
  const Cancel:TFunc<Boolean>;out Items:TArray<TProgramme>):Boolean;
procedure LoadProviderGuide(const URL, Portal, MAC, ProviderID: string; FullSchedule: Boolean;
  const OnResult: TProc<TArray<TProgramme>,Boolean>);

implementation

uses Winapi.Windows, System.SyncObjs, System.Net.URLClient, System.Net.HttpClient, System.JSON,
  System.NetEncoding, System.StrUtils, System.Generics.Collections, System.Hash,
  System.IOUtils, System.Threading, System.DateUtils, System.Math, System.RegularExpressions, PlayerPaths, IPTVXtream, IPTVMetadata, IPTVProviders, IPTVTaskScheduler, IPTVSQLite, IPTVProviderSettings;

const
  MaxCatalogCachePageBytes = 512 * 1024;
  // Separate the new wire contract and protected artwork locator from v2.
  CatalogCacheContract = 'v3:category-star:genre-zero:added';

type
  EIPTVAuthorization = class(EConvertError);
  EIPTVEndpoint = class(EConvertError);
  EIPTVUnreachable = class(EConvertError);
  EIPTVBusy = class(EConvertError);
  EIPTVUnsupported = class(EConvertError);
  TPageCryptBlob = record
    Size: DWORD;
    Data: PByte;
  end;

function CryptProtectData(var Input: TPageCryptBlob; Description: PWideChar;
  Entropy, Reserved, Prompt: Pointer; Flags: DWORD; var Output: TPageCryptBlob): BOOL;
  stdcall; external 'crypt32.dll';
function CryptUnprotectData(var Input: TPageCryptBlob; Description, Entropy,
  Reserved, Prompt: Pointer; Flags: DWORD; var Output: TPageCryptBlob): BOOL;
  stdcall; external 'crypt32.dll';

procedure QueueProviderWork(const Work:TProc; const Rejected:TProc = nil);
begin
  var Token := ScheduleIPTVTask('provider:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin if not Cancel.Cancelled then Work(); end);
  if (Token=nil) and Assigned(Rejected) then Rejected();
end;

procedure ReadTypedPlaylistReader(Reader:TTextReader; out GuideURL:string;
  const Publish:TProc<TIPTVCatalogItem>; const Base:string; const Cancel:TFunc<Boolean>);
var Line,NextLine,ExtInf,ExtGroup,DefaultAgent,DefaultReferer,Agent,Referer:string;
  Ch:TIPTVCatalogItem; Count:Integer; SawItem,HeaderSeen:Boolean;
  Builder:TStringBuilder; C:Integer; Total:Int64;
  function ReadBoundedLine(out Text:string):Boolean;
  begin
    Builder.Clear;
    while True do
    begin
      C := Reader.Read;
      if (C<0) or (C=10) or (C=13) then Break;
      Builder.Append(Char(C)); Inc(Total);
      if Builder.Length>131072 then raise EConvertError.Create('Playlist line size limit exceeded.');
      if Total>512*Int64(1024)*1024 then raise EConvertError.Create('Playlist size limit exceeded.');
      if (Total mod 4096=0) and Assigned(Cancel) and Cancel() then
        raise EAbort.Create('Catalog request cancelled.');
    end;
    if (C=13) and (Reader.Peek=10) then Reader.Read;
    Text := Trim(Builder.ToString);
    Result := (C>=0) or (Text<>'');
  end;
begin
  GuideURL := ''; Count := 0; Total := 0; ExtInf := ''; ExtGroup := '';
  DefaultAgent := ''; DefaultReferer := ''; SawItem := False; HeaderSeen := False;
  if (Reader=nil) or not Assigned(Publish) then Exit;
  Builder := TStringBuilder.Create;
  try
    while ReadBoundedLine(Line) do
    begin
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('Catalog request cancelled.');
      if (Line<>'') and (Line[1]=#$FEFF) then Delete(Line,1,1);
      if StartsText('#EXT-X-',Line) then raise EConvertError.Create('HLS is a stream, not a channel catalog.');
      if not SawItem and not HeaderSeen and StartsText('#EXTM3U',Line) then
      begin
        HeaderSeen := True;
        GuideURL := PlaylistAttribute(Line,'url-tvg');
        if GuideURL='' then GuideURL := PlaylistAttribute(Line,'x-tvg-url');
        if GuideURL='' then GuideURL := PlaylistAttribute(Line,'tvg-url');
        GuideURL := ResolveCatalogReference(Base,GuideURL);
        DefaultAgent := PlaylistAttribute(Line,'http-user-agent');
        if DefaultAgent='' then DefaultAgent := PlaylistAttribute(Line,'user-agent');
        DefaultReferer := PlaylistAttribute(Line,'http-referrer');
        if DefaultReferer='' then DefaultReferer := PlaylistAttribute(Line,'referrer');
        Continue;
      end;
      if StartsText('#EXTINF:',Line) then
      begin
        SawItem := True; ExtInf := Line; ExtGroup := ''; // A new record discards an orphan.
        Agent := PlaylistAttribute(ExtInf,'http-user-agent');
        if Agent='' then Agent := PlaylistAttribute(ExtInf,'user-agent');
        if Agent='' then Agent := DefaultAgent;
        Referer := PlaylistAttribute(ExtInf,'http-referrer');
        if Referer='' then Referer := PlaylistAttribute(ExtInf,'referrer');
        if Referer='' then Referer := DefaultReferer;
        Continue;
      end;
      if (ExtInf='') or (Line='') then Continue;
      if StartsText('#EXTVLCOPT:',Line) then
      begin
        var Directive := Trim(Copy(Line,Length('#EXTVLCOPT:')+1,MaxInt));
        var EqualsAt := Pos('=',Directive);
        if EqualsAt>1 then
        begin
          var OptionName := Trim(Copy(Directive,1,EqualsAt-1));
          var OptionValue := Trim(Copy(Directive,EqualsAt+1,MaxInt));
          if SameText(OptionName,'http-user-agent') then Agent := OptionValue
          else if SameText(OptionName,'http-referrer') then Referer := OptionValue;
        end;
        Continue;
      end;
      // #EXTGRP is the common group directive of playlists without group-title.
      if StartsText('#EXTGRP:',Line) then
      begin ExtGroup := Trim(Copy(Line,Length('#EXTGRP:')+1,MaxInt)); Continue; end;
      if StartsText('#',Line) then Continue;
      NextLine := Line;
      Ch := Default(TIPTVCatalogItem);
      Ch.StreamUrl := ResolveCatalogReference(Base,NextLine);
      Ch.Capabilities := ReadPlaylistCapabilities(ExtInf);
      Ch.PlaybackOptions := PlaylistPlaybackOptions(Agent,Referer);
      
      // Extract group-title
      Ch.Group := PlaylistAttribute(ExtInf, 'group-title');
      if Ch.Group = '' then Ch.Group := ExtGroup;
      if Ch.Group = '' then Ch.Group := 'General';
      
      // Extract tvg-logo
      Ch.Artwork := ResolveCatalogReference(Base,PlaylistAttribute(ExtInf, 'tvg-logo'));
      Ch.MediaKind := PlaylistAttribute(ExtInf, 'media-kind');
      if Ch.Capabilities.Radio then Ch.MediaKind := 'Live TV';
      Ch.ProviderID := PlaylistAttribute(ExtInf, 'provider-id');
      if Ch.Artwork<>'' then Ch.ArtworkCandidates := [Ch.Artwork];
      if StartsStr('vod/',Ch.ProviderID) or StartsStr('series/',Ch.ProviderID) then
      begin
        var Encoded := PlaylistAttribute(ExtInf,'artwork-alternates');
        if (Encoded<>'') and (Length(Encoded)<=65536) then
          for var Candidate in TNetEncoding.URL.Decode(Encoded).Split([#10],TStringSplitOptions.ExcludeEmpty) do
          begin
            if Length(Ch.ArtworkCandidates)>=5 then Break;
            if (Length(Candidate)>4096) or
               not TRegEx.IsMatch(Candidate,'^https?://[^@/?#\s\\]+(?:[/?#]|$)',[roIgnoreCase]) or
               TRegEx.IsMatch(Candidate,'["\s\\]') then Continue;
            var Duplicate := False;
            for var Known in Ch.ArtworkCandidates do
              if Known=Candidate then begin Duplicate := True; Break; end;
            if not Duplicate then Ch.ArtworkCandidates := Ch.ArtworkCandidates+[Candidate];
          end;
      end;
      Ch.SeriesKey := PlaylistAttribute(ExtInf,'series-id');
      Ch.SeasonNumber := EnsureRange(StrToIntDef(PlaylistAttribute(ExtInf,'season'),-1),-1,10000);
      Ch.EpisodeNumber := EnsureRange(StrToIntDef(PlaylistAttribute(ExtInf,'episode'),-1),-1,100000);
      Ch.TMDBID := Max(0,StrToIntDef(PlaylistAttribute(ExtInf,'tmdb-id'),0));
      Ch.Year := EnsureRange(StrToIntDef(PlaylistAttribute(ExtInf,'year'),0),0,9999);
      Ch.CategoryID := TNetEncoding.URL.Decode(PlaylistAttribute(ExtInf, 'provider-category'));
      Ch.Synopsis := TNetEncoding.URL.Decode(PlaylistAttribute(ExtInf, 'synopsis'));
      Ch.RatingSource := PlaylistAttribute(ExtInf, 'rating-source');
      var RatingText := PlaylistAttribute(ExtInf, 'rating');
      if RatingText <> '' then
        if not TryStrToFloat(RatingText, Ch.Rating, TFormatSettings.Invariant) or
           (Ch.Rating <= 0) or (Ch.Rating > 10) or IsNan(Ch.Rating) then
          Ch.Rating := 0;
      
      // Extract tvg-id
      Ch.TvgId := PlaylistAttribute(ExtInf, 'tvg-id');
      
      Ch.Name := PlaylistTitle(ExtInf);
      if Ch.Name='' then Ch.Name := PlaylistAttribute(ExtInf,'tvg-name');
      if Ch.Name='' then Ch.Name := 'Channel '+IntToStr(Count+1);
      if Ch.StreamURL='' then raise EConvertError.Create('Playlist item URL is invalid.');
      Publish(Ch);
      Inc(Count); ExtInf := ''; ExtGroup := '';
      if Count>1000000 then raise EConvertError.Create('Playlist item limit exceeded.');
    end;
    if not HeaderSeen and not SawItem then raise EConvertError.Create('The response is not a channel catalog.');
    if ExtInf<>'' then raise EConvertError.Create('The channel catalog ended inside a record.');
  finally Builder.Free; end;
end;

procedure ReadTypedPlaylistStream(Stream:TStream; out GuideURL:string;
  const Publish:TProc<TIPTVCatalogItem>; const Base:string; const Cancel:TFunc<Boolean>);
var Reader:TStreamReader;
begin
  Reader := TStreamReader.Create(Stream,TEncoding.UTF8,True,65536);
  try ReadTypedPlaylistReader(Reader,GuideURL,Publish,Base,Cancel);
  finally Reader.Free; end;
end;

procedure ReadTypedPlaylist(const AContent:string; out GuideURL:string;
  const Publish:TProc<TIPTVCatalogItem>; const Base:string);
var Reader:TStringReader;
begin
  GuideURL := '';
  if Trim(AContent)='' then Exit; // legacy empty-content wrapper; streaming imports stay strict
  // Preserve the legacy no-publication contract for an HLS input string.
  if TRegEx.IsMatch(AContent,'(?im)^\s*#EXT-X-') then Exit;
  Reader := TStringReader.Create(AContent);
  try ReadTypedPlaylistReader(Reader,GuideURL,Publish,Base);
  finally Reader.Free; end;
end;

function IPTVCacheDirectory(const Name: string): string;
var Root: string;
begin
  Root := GetEnvironmentVariable('VLC_IPTV_QA_CACHE_ROOT');
  if Root<>'' then
  begin
    if (GetEnvironmentVariable('VLC_SETTINGS_TEST_ID')='') or not TPath.IsPathRooted(Root) then
      raise EArgumentException.Create('Isolated absolute IPTV QA cache root required.');
    Exit(TPath.Combine(Root,Name));
  end;
  Result := PlayerCachePath(Name);
end;

function ProtectCatalogPage(const Bytes: TBytes; Protect: Boolean; MaxBytes: Integer = MaxCatalogCachePageBytes): TBytes;
var Input, Output: TPageCryptBlob; OK: BOOL;
begin
  Result := nil;
  if Length(Bytes)=0 then Exit;
  Input.Size := Length(Bytes); Input.Data := @Bytes[0];
  Output := Default(TPageCryptBlob);
  if Protect then
    OK := CryptProtectData(Input,nil,nil,nil,nil,1,Output)
  else
    OK := CryptUnprotectData(Input,nil,nil,nil,nil,1,Output);
  if not OK then Exit;
  try
    if (Output.Size > 0) and (Output.Size <= DWORD(MaxBytes)) then
    begin
      SetLength(Result,Output.Size);
      Move(Output.Data^,Result[0],Output.Size);
    end;
  finally
    LocalFree(HLOCAL(Output.Data));
  end;
end;

function ProtectIPTVData(const Bytes:TBytes; Protect:Boolean; MaxBytes:Integer):TBytes;
begin
  Result := nil;
  if (MaxBytes<=0) or (Length(Bytes)>MaxBytes) then Exit;
  Result := ProtectCatalogPage(Bytes,Protect,MaxBytes);
end;

function BuildStalkerCatalogQuery(const Kind, CategoryID: string; Page: Integer;
  const SearchTerm: string): string;
var Category: string;
begin
  if (Kind <> 'vod') and (Kind <> 'series') and (Kind<>'radio') and (Kind<>'itv') then
    raise EArgumentException.Create('Unsupported Stalker catalog kind.');
  if (Page<1) or (Page>100000) then
    raise EArgumentOutOfRangeException.Create('Invalid Stalker catalog page.');
  Category := CategoryID;
  if (Category = '') or (Category = '*') then Category := '*'
  else Category := TNetEncoding.URL.Encode(Category);
  if Kind='itv' then
  begin
    Result := 'type=itv&action=get_ordered_list&genre='+Category+'&p='+IntToStr(Page);
    if SearchTerm<>'' then Result := Result+'&search='+TNetEncoding.URL.Encode(Copy(SearchTerm,1,256));
    Exit;
  end;
  Result := 'type='+Kind+'&action=get_ordered_list&sortby='+IfThen(Kind='radio','number','added');
  if Kind='vod' then Result := Result+'&genre=0';
  Result := Result+'&category='+Category+'&p='+IntToStr(Page);
  if SearchTerm<>'' then Result := Result+'&search='+TNetEncoding.URL.Encode(Copy(SearchTerm,1,256));
end;

type
  TStalkerSession = record
    Token, Portal, MAC, Endpoint, Base, ProfileIdentity: string;
    ExpiresTick, NextWatchdogTick: UInt64;
    WatchdogIntervalMS:Cardinal;
    TokenFree, WatchdogPending:Boolean;
  end;
  TStalkerMetadataSnapshot = record
    JsonText: string;
    ExpiresTick: UInt64;
  end;

var
  GStalkerLock: TCriticalSection = nil;
  GStalkerAuthLocks: array[0..31] of TCriticalSection;
  GStalkerGuideLocks: array[0..7] of TCriticalSection;
  GStalkerSessions: TDictionary<string, TStalkerSession> = nil;
  GStalkerMetadata: TDictionary<string, TStalkerMetadataSnapshot> = nil;
  GStalkerGuides: TDictionary<string, TStalkerMetadataSnapshot> = nil;
  GStalkerCountLock: TCriticalSection = nil;
  GWireTraceRows: Integer = 0;

type
  // How many requests one portal account takes at a time. Many portals allow
  // a single connection and answer 403/429/5xx to the second: the first such
  // refusal turns the account to one request at a time for this session.
  TStalkerGate = record
    Limit, Busy, Waiting, Silent: Integer;
    // Portals close the door on an address that asks too often (the owner's
    // did after about 200 requests in two minutes): a short burst is free,
    // then one request a second. Down: it stopped answering a moment ago.
    Credit: Double;
    CreditTick, DownUntil: UInt64;
  end;

var
  GStalkerGates: TDictionary<string, TStalkerGate> = nil;
  GStalkerMoves: TDictionary<string, string> = nil;

const
  StalkerBurst = 18;

function StalkerGateFor(const Account: string): TStalkerGate;
begin
  if GStalkerGates = nil then GStalkerGates := TDictionary<string, TStalkerGate>.Create;
  if not GStalkerGates.TryGetValue(Account, Result) then
  begin
    Result := Default(TStalkerGate);
    Result.Limit := 3;
    Result.Credit := StalkerBurst;
  end;
end;

procedure ShiftStalkerGate(const Account: string; Busy, Waiting: Integer);
begin
  var Gate := StalkerGateFor(Account);
  Inc(Gate.Busy, Busy);
  Inc(Gate.Waiting, Waiting);
  GStalkerGates.AddOrSetValue(Account, Gate);
end;

// Background work (category counts) only runs while nobody else waits.
procedure EnterStalkerGate(const Account: string; Background, Unpaced: Boolean; const Alive: TFunc<Boolean>;
  Deadline: UInt64);
begin
  var Listed := False;
  while True do
  begin
    if Assigned(Alive) and not Alive() or ((Deadline <> 0) and (GetTickCount64 >= Deadline)) then
    begin
      if Listed then
      begin
        GStalkerLock.Enter;
        try ShiftStalkerGate(Account, 0, -1); finally GStalkerLock.Leave; end;
      end;
      raise EAbort.Create('Portal request cancelled.');
    end;
    GStalkerLock.Enter;
    try
      var Gate := StalkerGateFor(Account);
      var Tick := GetTickCount64;
      if Gate.CreditTick <> 0 then
        Gate.Credit := Min(StalkerBurst, Gate.Credit + (Tick - Gate.CreditTick) / 1000);
      Gate.CreditTick := Tick;
      GStalkerGates.AddOrSetValue(Account, Gate);
      if Gate.DownUntil > Tick then
      begin
        if Listed then ShiftStalkerGate(Account, 0, -1);
        raise EIPTVUnreachable.Create('The portal did not answer.');
      end;
      if (Unpaced or (Gate.Credit >= 1)) and (Gate.Busy < Gate.Limit) and (not Background or ((Gate.Waiting = 0) and (Gate.Busy < Max(1, Gate.Limit - 1)))) then
      begin
        Gate.Credit := Max(0, Gate.Credit - 1);
        GStalkerGates.AddOrSetValue(Account, Gate);
        ShiftStalkerGate(Account, 1, -Ord(Listed));
        Exit;
      end;
      if not Listed and not Background then
      begin
        ShiftStalkerGate(Account, 0, 1);
        Listed := True;
      end;
    finally GStalkerLock.Leave; end;
    Sleep(12);
  end;
end;

// Refused: the portal would not take this request beside the others.
procedure LeaveStalkerGate(const Account: string; Refused, Silent: Boolean);
begin
  GStalkerLock.Enter;
  try
    ShiftStalkerGate(Account, -1, 0);
    var State := StalkerGateFor(Account);
    if Silent then Inc(State.Silent) else State.Silent := 0;
    // Asking again and again keeps a closed door closed.
    if State.Silent >= 2 then begin State.Silent := 0; State.DownUntil := GetTickCount64 + 8000; end;
    GStalkerGates.AddOrSetValue(Account, State);
    if Refused then
    begin
      var Gate := StalkerGateFor(Account);
      Gate.Limit := 1;
      GStalkerGates.AddOrSetValue(Account, Gate);
    end;
  finally GStalkerLock.Leave; end;
end;

// A portal may answer from another scheme, port or path of the same host
// (usually http to https). Never follow it to a different host: the request
// carries the account.
function StalkerAddress(const Endpoint: string): string;
begin
  Result := Endpoint;
  GStalkerLock.Enter;
  try
    if Assigned(GStalkerMoves) then GStalkerMoves.TryGetValue(Endpoint, Result);
    if Result = '' then Result := Endpoint;
  finally GStalkerLock.Leave; end;
end;

function MoveStalkerAddress(const Endpoint, From, Location: string): Boolean;
begin
  Result := False;
  var Target := ResolveCatalogReference(From, Location);
  var Mark := Pos('?', Target);
  if Mark > 0 then Delete(Target, Mark, MaxInt);
  if not IsHTTPReference(Target) or not EndsText('.php', Target) or (Target = From) then Exit;
  var Old := TURI.Create(From);
  var Fresh := TURI.Create(Target);
  if SameText(Old.Scheme, 'https') and not SameText(Fresh.Scheme, 'https') then Exit;
  var OldHost := LowerCase(Old.Host);
  var FreshHost := LowerCase(Fresh.Host);
  if StartsStr('www.', OldHost) then Delete(OldHost, 1, 4);
  if StartsStr('www.', FreshHost) then Delete(FreshHost, 1, 4);
  if OldHost <> FreshHost then Exit;
  GStalkerLock.Enter;
  try
    if GStalkerMoves = nil then GStalkerMoves := TDictionary<string, string>.Create;
    GStalkerMoves.AddOrSetValue(Endpoint, Target);
  finally GStalkerLock.Leave; end;
  Result := True;
end;

// Counts are metadata, not a second catalog. No HTTP requests are needed to
// restore the index. Each row expires independently; DPAPI and the full source
// key protect account isolation. V3 page caches retain their existing format.
function CountSummaryPath(const Portal, MAC: string; out Key: string): string;
begin
  Key := THashSHA2.GetHashString(CatalogCacheContract+#0+'counts-v1'+#0+Portal+#0+MAC);
  Result := TPath.Combine(IPTVCacheDirectory('stalker-catalog-v3'),Key+'.counts');
end;

function ReadCountSummary(const Path, Key: string): string;
var Data: string; P: TArray<string>; N: Integer; Stamp, NowStamp: Int64;
    Lines: TStringList;
begin
  Result := '';
  try
    if not TFile.Exists(Path) or (TFile.GetSize(Path)>MaxCatalogCachePageBytes) then Exit;
    Data := TEncoding.UTF8.GetString(ProtectCatalogPage(TFile.ReadAllBytes(Path),False));
    if not StartsStr(Key+#10,Data) then Exit;
    Delete(Data,1,Length(Key)+1);
    NowStamp := DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now));
    Lines := TStringList.Create;
    try
      for var Line in Data.Split([#10],TStringSplitOptions.ExcludeEmpty) do
      begin
        P := Line.TrimRight([#13]).Split([#9]);
        if Length(P)<>4 then Continue;
        if ((P[0]<>'vod') and (P[0]<>'series')) or (P[1]='') or
           (Length(P[1])>512) or not TryStrToInt(P[2],N) or (N<0) or
           not TryStrToInt64(P[3],Stamp) or (Stamp>NowStamp+300) or
           (Stamp<NowStamp-7*24*60*60) then Continue;
        Lines.Add(Line.TrimRight([#13]));
        if Lines.Count>=4096 then Break;
      end;
      Result := Lines.Text;
    finally Lines.Free; end;
  except
    // Metadata cache is optional; corrupt data cannot block the catalog.
    Result := '';
  end;
end;

function HasKnownItems(const Portal, MAC, Kind, Category: string): Boolean;
var Key, Path, Encoded: string; N: Integer;
begin
  // True when a saved count says this category (or, for the whole section,
  // any category of this kind) has items. Used to reject an empty answer
  // from a busy/refusing portal instead of storing it as "0".
  Result := False;
  try
    Path := CountSummaryPath(Portal,MAC,Key);
    Encoded := TNetEncoding.URL.Encode(Category);
    var All := (Category='') or (Category='*');
    if All then Encoded := '*';
    for var Line in ReadCountSummary(Path,Key).Split([#10],TStringSplitOptions.ExcludeEmpty) do
    begin
      var P := Line.TrimRight([#13]).Split([#9]);
      if (Length(P)<>4) or (P[0]<>Kind) or not TryStrToInt(P[2],N) or (N<=0) then Continue;
      if All or (P[1]=Encoded) then Exit(True);
    end;
  except
    Result := False;
  end;
end;

procedure SaveCountSummary(const Portal, MAC, Kind, Category: string; Total: Integer);
var Key, Path, EncodedCategory, Prefix, Temp: string; Lines: TStringList;
    Bytes: TBytes;
begin
  if (Total<0) or ((Kind<>'vod') and (Kind<>'series')) then Exit;
  // Never replace a known non-empty count with an empty provider answer.
  if (Total=0) and HasKnownItems(Portal,MAC,Kind,Category) then Exit;
  try
    Path := CountSummaryPath(Portal,MAC,Key);
    EncodedCategory := TNetEncoding.URL.Encode(Category);
    if (Category='') or (Category='*') then EncodedCategory := '*';
    if Length(EncodedCategory)>512 then Exit;
    Prefix := Kind+#9+EncodedCategory+#9;
    GStalkerCountLock.Enter;
    try
      Lines := TStringList.Create;
      try
        Lines.Text := ReadCountSummary(Path,Key);
        for var I := Lines.Count-1 downto 0 do
          if StartsStr(Prefix,Lines[I]) then Lines.Delete(I);
        while Lines.Count>=4096 do Lines.Delete(0);
        Lines.Add(Prefix+IntToStr(Total)+#9+
          IntToStr(DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now))));
        Bytes := ProtectCatalogPage(TEncoding.UTF8.GetBytes(Key+#10+Lines.Text),True);
        if Length(Bytes)=0 then Exit;
        TDirectory.CreateDirectory(ExtractFileDir(Path));
        Temp := Path+'.'+TGUID.NewGuid.ToString+'.tmp';
        try
          TFile.WriteAllBytes(Temp,Bytes);
          if not MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
            RaiseLastOSError;
        finally
          if TFile.Exists(Temp) then TFile.Delete(Temp);
        end;
      finally Lines.Free; end;
    finally GStalkerCountLock.Leave; end;
  except
    // The provider response remains usable if persisting counts fails.
  end;
end;

procedure LoadStalkerCountSummary(const Portal, MAC: string;
  const IsCurrent: TFunc<Boolean>; const OnCounts: TProc<string>);
begin
  QueueProviderWork(
    procedure
    begin
      if not IsCurrent() then Exit;
      var Key, Path, Counts: string;
      try
        Path := CountSummaryPath(Portal,MAC,Key);
        GStalkerCountLock.Enter;
        try Counts := ReadCountSummary(Path,Key);
        finally GStalkerCountLock.Leave; end;
        if IsCurrent() and (Counts<>'') then OnCounts(Counts);
      except
        // Optional disk index; do not require network or affect live playback.
      end;
    end);
end;

procedure TraceStalkerWire(const Query: string; Status: Integer; BodyBytes: Int64;
  HTTPms, JSONms: UInt64; Success: Boolean);
var Path, Kind, Action: string; M: TMatch;
begin
  Path := GetEnvironmentVariable('VLC_IPTV_WIRE_TRACE');
  if Path='' then Exit;
  try
    Kind := 'other'; Action := 'other';
    M := TRegEx.Match(Query,'(?:^|&)type=(stb|itv|vod|series|radio|watchdog)(?:&|$)');
    if M.Success then Kind := M.Groups[1].Value;
    M := TRegEx.Match(Query,'(?:^|&)action=(handshake|get_profile|get_categories|get_genres|get_all_channels|get_ordered_list|create_link|get_epg_info|get_short_epg|get_main_info|get_events)(?:&|$)');
    if M.Success then Action := M.Groups[1].Value;
    GStalkerLock.Enter;
    try
      Inc(GWireTraceRows);
      if GWireTraceRows=50001 then TFile.AppendAllText(Path,'overflow'+sLineBreak,TEncoding.UTF8);
      if GWireTraceRows>50000 then Exit;
      TFile.AppendAllText(Path,Format('%d,%s,%s,%d,%d,%d,%d,%s%s',
        [GetTickCount64,Kind,Action,Status,BodyBytes,HTTPms,JSONms,BoolToStr(Success,True),sLineBreak]),TEncoding.UTF8);
    finally GStalkerLock.Leave; end;
  except
    // Optional QA tracing must not change the provider request outcome.
  end;
end;

function StalkerProfileIdentity(const Profile:TStalkerProfile):string;
begin
  Result := '';
  if (Profile.Login<>'') or (Profile.Password<>'') or (Profile.Serial<>'') or
    (Profile.DeviceID<>'') or (Profile.DeviceID2<>'') or (Profile.Signature<>'') then
    Result := '|'+THashSHA2.GetHashString(Profile.Login+#0+Profile.Password+#0+
      Profile.Serial+#0+Profile.DeviceID+#0+Profile.DeviceID2+#0+Profile.Signature);
end;

function TryGetStalkerSession(const Key:string; out Session:TStalkerSession):Boolean;
begin
  Result := False; Session := Default(TStalkerSession);
  if GStalkerLock = nil then Exit;
  GStalkerLock.Enter;
  try
    Result := (GStalkerSessions<>nil) and GStalkerSessions.TryGetValue(Key,Session) and
      (GetTickCount64<Session.ExpiresTick) and (Session.TokenFree or (Session.Token<>''));
  finally
    GStalkerLock.Leave;
  end;
end;

procedure SaveStalkerSession(const Key:string; const Session:TStalkerSession);
var OldestKey:string; Oldest:UInt64;
begin
  if (GStalkerLock=nil) or (not Session.TokenFree and (Session.Token='')) then Exit;
  GStalkerLock.Enter;
  try
    if GStalkerSessions = nil then GStalkerSessions := TDictionary<string, TStalkerSession>.Create;
    if not GStalkerSessions.ContainsKey(Key) and (GStalkerSessions.Count>=64) then
    begin
      Oldest := High(UInt64); OldestKey := '';
      for var Pair in GStalkerSessions do
        if Pair.Value.ExpiresTick<Oldest then
        begin Oldest := Pair.Value.ExpiresTick; OldestKey := Pair.Key; end;
      if OldestKey<>'' then GStalkerSessions.Remove(OldestKey);
    end;
    GStalkerSessions.AddOrSetValue(Key,Session);
  finally
    GStalkerLock.Leave;
  end;
end;

procedure ClearStalkerToken(const Key: string);
begin
  if GStalkerLock = nil then Exit;
  GStalkerLock.Enter;
  try
    if GStalkerSessions <> nil then GStalkerSessions.Remove(Key);
  finally
    GStalkerLock.Leave;
  end;
end;

type
  TBoundedStream = class(TMemoryStream)
  private
    FMaximum:Int64;
    FCancel:TFunc<Boolean>;
    FDeadline:UInt64;
  public
    constructor Create(Maximum:Int64 = 32*1024*1024;
      const Cancel:TFunc<Boolean> = nil; Deadline:UInt64 = 0);
    function Write(const Buffer; Count: Longint): Longint; override;
    procedure Receive(const Sender:TObject; AContentLength,AReadCount:Int64; var Abort:Boolean);
  end;
  TPlaylistRequest = class(TInterfacedObject, IPlaylistRequest, ITypedCatalogRequest, ITypedCatalogDetails)
  private
    FURL, FContent, FError: string;
    FTyped, FRefresh, FPartialCatalog, FNativeXtream: Boolean;
    FGuideURL:string;
    FTotalCount:Int64;
    FItems: TArray<TIPTVCatalogItem>;
    FMAC, FCommand: string;
    FFinished: Integer;
    FTimings: string;
    FPreview: TProc<string>;
    FCatalogType: string;
    FTitleID: string;
    FGuideChannelID: string;
    FGuideFullSchedule: Boolean;
    FArchiveChannel:string;
    FArchiveStart,FArchiveEnd:Int64;
    FArchiveBrowse:Boolean;
    FSearchTerm: string;
    FResolveMovie: Boolean;
    FLastHTTPStatus: Integer;
    FCategoryID: string;
    FCategoryTitle: string;
    FMaxPages, FStartPage, FPageRows, FPageTotal: Integer;
    FCompatibilityLimit:Integer;
    FResponseLimit:Int64;
    FRequestDeadline:UInt64;
    FCategoriesOnly: Boolean;
    FBackground: Boolean;
    FRawQuery: string;
    FOnCatalog: TProc<string>;
    FOnCategories: TProc<string, string>;
    FOnTotal: TProc<string, Integer>;
    FIsCurrent: TFunc<Boolean>;
    function StalkerContent(HTTP: THTTPClient): string;
    procedure Receive(const Sender:TObject; AContentLength,AReadCount:Int64; var Abort:Boolean);
  public
    constructor Create(const URL: string);
    constructor CreateStalker(const Portal, MAC, Command: string; const Preview: TProc<string>);
    function Finished: Boolean;
    function Content: string;
    function ErrorText: string;
    function HasTypedCatalog: Boolean;
    function CatalogItems: TArray<TIPTVCatalogItem>;
    function GuideURL:string;
    function PartialCatalog:Boolean;
    function TotalCount:Int64;
    function NativeXtream:Boolean;
    function Timings: string;
    procedure Execute;
  end;

constructor TBoundedStream.Create(Maximum:Int64; const Cancel:TFunc<Boolean>; Deadline:UInt64);
begin inherited Create; FMaximum := Maximum; FCancel := Cancel; FDeadline := Deadline; end;

function TBoundedStream.Write(const Buffer; Count: Longint): Longint;
begin
  if Assigned(FCancel) and FCancel() then raise EAbort.Create('Provider request cancelled.');
  if (FDeadline<>0) and (GetTickCount64>=FDeadline) then
    raise EStreamError.Create('Provider request time limit exceeded.');
  if (Count<0) or (Position + Count > FMaximum) then
    raise EStreamError.Create('The provider response exceeds its memory limit.');
  Result := inherited Write(Buffer, Count);
end;

procedure TBoundedStream.Receive(const Sender:TObject; AContentLength,AReadCount:Int64; var Abort:Boolean);
begin
  Abort := (Assigned(FCancel) and FCancel()) or
    ((FDeadline<>0) and (GetTickCount64>=FDeadline)) or
    (AContentLength>FMaximum) or (AReadCount>FMaximum);
end;

function SendStalkerWatchdog(const Session:TStalkerSession; Initialize:Boolean;
  const IsCurrent:TFunc<Boolean>):Boolean;
var HTTP:THTTPClient; Data:TBoundedStream; Root:TJSONValue; Body:UTF8String;
  Status:Integer; Started:UInt64;
begin
  Result := False;
  if Session.TokenFree or (Session.Token='') or not Assigned(IsCurrent) or not IsCurrent() then Exit;
  var Cancelled:TFunc<Boolean> := function:Boolean begin Result := not IsCurrent(); end;
  var Deadline := GetTickCount64+5000; Started := GetTickCount64; Status := 0;
  var Query := 'type=watchdog&action=get_events&event_active_id=0&cur_play_type=0&init='+IntToStr(Ord(Initialize));
  HTTP := THTTPClient.Create; Data := TBoundedStream.Create(65536,Cancelled,Deadline);
  try
    try
      HTTP.HandleRedirects := False; HTTP.ConnectionTimeout := 2000; HTTP.ResponseTimeout := 3000;
      HTTP.OnReceiveData := Data.Receive; HTTP.UserAgent := StalkerStreamUserAgent;
      HTTP.CustomHeaders['X-User-Agent'] := 'Model: MAG250; Link: WiFi';
      HTTP.CustomHeaders['Cookie'] := 'mac='+TNetEncoding.URL.Encode(Trim(Session.MAC))+'; stb_lang=en; timezone=UTC';
      HTTP.CustomHeaders['Referer'] := Session.Base+'/c/';
      HTTP.CustomHeaders['Authorization'] := 'Bearer '+Session.Token;
      if not IsCurrent() then Exit;
      Status := HTTP.Get(StalkerAddress(Session.Endpoint)+'?'+Query+'&JsHttpRequest=1-xml',Data).StatusCode;
      if not IsCurrent() or (GetTickCount64>=Deadline) or (Status<>200) then Exit;
      SetString(Body,PAnsiChar(Data.Memory),Data.Size);
      if ProviderAuthFailureBody(UTF8ToString(Body)) then Exit;
      Root := TJSONObject.ParseJSONValue(UTF8ToString(Body));
      try Result := Assigned(Root) and not ProviderAuthExpired(Root);
      finally Root.Free; end;
    except
      // A watchdog failure is advisory. Never reauthenticate, invalidate the
      // token, or retry from here; stream ownership is the player's decision.
      Result := False;
    end;
  finally
    TraceStalkerWire(Query,Status,Data.Size,GetTickCount64-Started,0,Result);
    HTTP.Free; Data.Free; Cancelled := nil;
  end;
end;

procedure SettleStalkerWatchdog(const Key,Token:string; Success:Boolean);
var Session:TStalkerSession;
begin
  GStalkerLock.Enter;
  try
    if (GStalkerSessions=nil) or not GStalkerSessions.TryGetValue(Key,Session) or
      Session.TokenFree or (Session.Token<>Token) then Exit;
    Session.WatchdogPending := False;
    if Success then Session.ExpiresTick := GetTickCount64+10*60*1000;
    GStalkerSessions.AddOrSetValue(Key,Session);
  finally GStalkerLock.Leave; end;
end;

procedure PulseStalkerPlayback(const Portal,MAC:string; const IsCurrent:TFunc<Boolean>);
var Selected:TStalkerSession; Key:string;
begin
  if not Assigned(IsCurrent) or not IsCurrent() then Exit;
  var Identity := StalkerProfileIdentity(StalkerProfileFor(Portal,MAC));
  Key := ''; Selected := Default(TStalkerSession);
  var NowTick := GetTickCount64;
  GStalkerLock.Enter;
  try
    if GStalkerSessions=nil then Exit;
    for var Pair in GStalkerSessions do
      if (Pair.Value.Portal=Portal) and SameText(Pair.Value.MAC,Trim(MAC)) and
        (Pair.Value.ProfileIdentity=Identity) and not Pair.Value.TokenFree and
        not Pair.Value.WatchdogPending and (Pair.Value.Token<>'') and
        (Pair.Value.ExpiresTick>NowTick) and (Pair.Value.NextWatchdogTick<=NowTick) then
      begin Key := Pair.Key; Selected := Pair.Value; Break; end;
    if Key='' then Exit;
    Selected.WatchdogPending := True;
    Selected.NextWatchdogTick := NowTick+Selected.WatchdogIntervalMS;
    GStalkerSessions.AddOrSetValue(Key,Selected);
  finally GStalkerLock.Leave; end;
  var Scheduled := ScheduleIPTVTask('provider:watchdog:'+THashSHA2.GetHashString(Key),tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    var OK:Boolean;
    begin
      OK := False;
      try
        var Current:TFunc<Boolean> := function:Boolean begin Result := not Cancel.Cancelled and IsCurrent(); end;
        if Current() then OK := SendStalkerWatchdog(Selected,False,Current);
        Current := nil;
      finally SettleStalkerWatchdog(Key,Selected.Token,OK); end;
    end);
  if Scheduled=nil then SettleStalkerWatchdog(Key,Selected.Token,False);
end;

constructor TPlaylistRequest.Create(const URL: string);
begin
  inherited Create;
  FURL := URL;
  FPageTotal := -1; FTotalCount := -1; FResponseLimit := 32*Int64(1024)*1024;
end;

constructor TPlaylistRequest.CreateStalker(const Portal, MAC, Command: string; const Preview: TProc<string>);
begin
  Create(Portal);
  FMAC := MAC;
  FCommand := Command;
  FPreview := Preview;
end;

function CleanPlaylistField(const Text: string): string;
begin
  Result := Text.Replace('"', '''').Replace(#13, ' ').Replace(#10, ' ');
end;
// Panels send the same field as text, number, null, false or an empty list.
// Only real text counts; one odd field must never lose the row or the page.
function PortalText(Entry: TJSONValue; const Field: string; const Fallback: string = ''): string;
begin
  Result := Trim(ProviderJSONText(Entry,Field,Fallback));
  if SameText(Result,'false') or SameText(Result,'null') then Result := Fallback;
end;

function PortalYes(Entry: TJSONValue; const Field: string): Boolean;
begin
  var Text := PortalText(Entry,Field);
  Result := (Text<>'') and (Text<>'0');
end;

// Some panels answer a list as {"0":{...},"1":{...}}, bare, or false when empty.
procedure SettlePortalList(Root: TJSONValue; const Query: string);
  function Listed(Value: TJSONValue): TJSONArray;
  begin
    Result := TJSONArray.Create;
    if Value is TJSONObject then
    begin
      for var Pair in TJSONObject(Value) do
        if Pair.JsonValue is TJSONObject then Result.AddElement(Pair.JsonValue.Clone as TJSONValue);
    end
    else if Value is TJSONArray then
      for var Row in TJSONArray(Value) do Result.AddElement(Row.Clone as TJSONValue);
  end;
begin
  if not (Root is TJSONObject) then Exit;
  var Top := TJSONObject(Root);
  var JS := Top.FindValue('js');
  if JS=nil then Exit;
  if ContainsText(Query,'action=get_genres') or ContainsText(Query,'action=get_categories') then
  begin
    if JS is TJSONArray then Exit;
    var Rows: TJSONArray;
    if JS.FindValue('data') is TJSONArray then Rows := Listed(JS.FindValue('data')) else Rows := Listed(JS);
    if Rows.Count=0 then begin Rows.Free; Exit; end;
    Top.RemovePair('js').Free; Top.AddPair('js',Rows);
  end
  else if ContainsText(Query,'action=get_ordered_list') or ContainsText(Query,'action=get_all_channels') then
  begin
    if JS is TJSONObject then
    begin
      var Data := JS.FindValue('data');
      if (Data=nil) or (Data is TJSONArray) then Exit;
      var Rows := Listed(Data);
      TJSONObject(JS).RemovePair('data').Free; TJSONObject(JS).AddPair('data',Rows);
    end
    else if JS is TJSONArray then
    begin
      var Body := TJSONObject.Create; Body.AddPair('data',Listed(JS));
      Top.RemovePair('js').Free; Top.AddPair('js',Body);
    end;
  end;
end;

function PortalArtworkCandidates(Entry: TJSONValue; const Base: string;
  const Fields: array of string): TArray<string>;
begin
  Result := nil;
  var Origin := Base;
  var PathStart := PosEx('/', Base, Pos('://', Base) + 3);
  if PathStart > 0 then Origin := Copy(Base, 1, PathStart - 1);
  for var Field in Fields do
  begin
    var Value := PortalText(Entry,Field);
    if (Value = '') or (Value = '0') or SameText(Value, 'N/A') or ContainsText(Value, 'no-cover') then Continue;
    if StartsStr('//', Value) then
      Value := Copy(Origin, 1, Pos(':', Origin)) + Value
    else if not TRegEx.IsMatch(Value, '^[a-zA-Z][a-zA-Z0-9+.-]*:') then
      Value := Origin + '/' + Value.TrimLeft(['/']);
    if (Length(Value)>4096) or
       not TRegEx.IsMatch(Value, '^https?://[^@/?#\s\\]+(?:[/?#]|$)', [roIgnoreCase]) or
       TRegEx.IsMatch(Value, '["\s\\]') then Continue;
    var Duplicate := False;
    for var Known in Result do if Known=Value then begin Duplicate := True; Break; end;
    if not Duplicate then Result := Result + [Value];
    if Length(Result)>=5 then Break;
  end;
end;

function PortalArtwork(Entry: TJSONValue; const Base: string;
  const Fields: array of string): string;
begin
  Result := '';
  var Candidates := PortalArtworkCandidates(Entry,Base,Fields);
  if Length(Candidates)>0 then Result := Candidates[0];
end;

function PortalRatingFields(Entry: TJSONValue): string;
const
  Fields: array[0..3] of string = ('rating_imdb', 'rating', 'rating_5based', 'rating_tmdb');
  Sources: array[0..3] of string = ('IMDb', 'Provider', 'Provider', 'TMDB');
begin
  Result := '';
  for var Index := Low(Fields) to High(Fields) do
  begin
    var Value := Entry.FindValue(Fields[Index]);
    var Rating: Double;
    if (Value = nil) or not TryStrToFloat(Value.Value, Rating, TFormatSettings.Invariant) or
       not ((Rating > 0) and (Rating <= 10)) then Continue;
    if Index = 2 then
    begin
      if Rating > 5 then Continue;
      Rating := Rating * 2;
    end;
    Exit(' rating="' + FloatToStr(Rating, TFormatSettings.Invariant) +
      '" rating-source="' + Sources[Index] + '"');
  end;
end;
// "ffmpeg http://…", "ffrt3 http://…", "auto /media/…": the address after the
// player word.
function StreamPart(const Command: string): string;
begin
  Result := Trim(Command);
  var Gap := Pos(' ',Result);
  if Gap=0 then Exit;
  var Rest := Trim(Copy(Result,Gap+1,MaxInt));
  if StartsText('http://',Rest) or StartsText('https://',Rest) or StartsStr('/',Rest) or StartsStr('?',Rest) then
    Result := Rest;
end;

// A list address that already names a real server; localhost is an order to
// the portal, never a place to play from.
function PortalStream(const Command: string): string;
begin
  Result := StreamPart(Command);
  if not IsHTTPReference(Result) or
    TRegEx.IsMatch(Result,'^https?://(?:localhost|127\.|0\.0\.0\.0|\[)',[roIgnoreCase]) or
    TRegEx.IsMatch(Result,'stream=(?:&|$)',[roIgnoreCase]) then Result := '';
end;

function TPlaylistRequest.StalkerContent(HTTP: THTTPClient): string;
var Endpoint, Base, Token: string;
    Root, Link: TJSONValue; Output: TStringBuilder;
  var SessionKey: string;
  var Reauthenticated: Boolean;
  var Profile:TStalkerProfile;
  var ProfileIdentity:string;
  var Session:TStalkerSession;
  function FetchOnce(const Query: string): TJSONValue;
  var Data: TBoundedStream; Response: IHTTPResponse; Bytes: UTF8String;
  begin
    var Started := GetTickCount64;
    FLastHTTPStatus := 0;
    if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
    if (FRequestDeadline<>0) and (GetTickCount64>=FRequestDeadline) then
      raise EAbort.Create('Portal discovery time limit exceeded.');
    var Received: UInt64 := 0;
    var Parsed: UInt64 := 0;
    var Success := False;
    Data := TBoundedStream.Create(FResponseLimit);
    try
      var Address := StalkerAddress(Endpoint);
      try
        Response := HTTP.Get(Address + '?' + Query + '&JsHttpRequest=1-xml', Data);
      except
        on E: ENetException do raise EIPTVUnreachable.Create('The portal did not answer.');
      end;
      FLastHTTPStatus := Response.StatusCode;
      if (FLastHTTPStatus = 301) or (FLastHTTPStatus = 302) or (FLastHTTPStatus = 307) or (FLastHTTPStatus = 308) then
      begin
        if MoveStalkerAddress(Endpoint, Address, Response.HeaderValue['Location']) then
          raise EIPTVBusy.Create('The portal moved.');
        raise EIPTVEndpoint.Create('The portal endpoint is unavailable.');
      end;
      if (FLastHTTPStatus = 408) or (FLastHTTPStatus = 429) or (FLastHTTPStatus = 500) or
         ((FLastHTTPStatus >= 502) and (FLastHTTPStatus < 600)) then
        raise EIPTVBusy.Create('The portal is busy.');
      Received := GetTickCount64;
{$IFDEF LIVE_END_QA}
      if (FCommand <> '') and ContainsText(Query, 'action=create_link&') then
        Writeln('create_link HTTP=',Response.StatusCode,' tick=',GetTickCount64,
          ' elapsed=',GetTickCount64-Started,' bytes=',Data.Size);
{$ENDIF}
      if (Response.StatusCode=401) or (Response.StatusCode=403) then
        raise EIPTVAuthorization.Create('Source authorization failed.');
      if (Response.StatusCode=404) or (Response.StatusCode=405) or (Response.StatusCode=410) or
        (Response.StatusCode=501) then raise EIPTVEndpoint.Create('The portal endpoint is unavailable.');
      if Response.StatusCode <> 200 then
        raise EConvertError.Create('The portal request failed.');
      SetString(Bytes, PAnsiChar(Data.Memory), Data.Size);
      if ProviderAuthFailureBody(UTF8ToString(Bytes)) then
      begin FLastHTTPStatus := 401; raise EIPTVAuthorization.Create('Source authorization failed.'); end;
      Result := TJSONObject.ParseJSONValue(UTF8ToString(Bytes));
      if Result = nil then raise EIPTVEndpoint.Create('The portal returned an invalid response.');
      SettlePortalList(Result,Query);
      if ProviderAuthExpired(Result) then
      begin
        Result.Free; Result := nil; FLastHTTPStatus := 401;
        raise EIPTVAuthorization.Create('Source authorization failed.');
      end;
      if Assigned(FIsCurrent) and not FIsCurrent() then
      begin Result.Free; Result := nil; Abort; end;
      Parsed := GetTickCount64;
      Success := True;
      var Action := Pos('action=', Query) + Length('action=');
      var Stop := PosEx('&', Query, Action);
      if Stop = 0 then Stop := Length(Query) + 1;
      if FCatalogType = '' then
        FTimings := FTimings + Copy(Query, Action, Stop - Action) + '=' +
          UIntToStr(Received - Started) + 'ms HTTP+' + UIntToStr(GetTickCount64 - Received) + 'ms JSON ';
    finally
      var EndTick := GetTickCount64;
      if Received=0 then Received := EndTick;
      if Parsed=0 then Parsed := EndTick;
      TraceStalkerWire(Query,FLastHTTPStatus,Data.Size,Received-Started,Parsed-Received,Success);
      Data.Free;
    end;
  end;
  function FetchResponse(const Query: string): TJSONValue;
  const Pauses: array[0..3] of Cardinal = (350, 1200, 2500, 4500);
  begin
    var Account := Base+'|'+UpperCase(Trim(FMAC));
    for var Attempt := 0 to High(Pauses) do
    begin
      // Playback never waits for its turn; a live list read page by page has
      // its own window of requests.
      EnterStalkerGate(Account, FBackground, (FCommand<>'') or ContainsText(Query,'type=itv&action=get_ordered_list'),
        FIsCurrent, FRequestDeadline);
      var Refused := False; var Silent := False;
      try
        try
          Exit(FetchOnce(Query));
        except
          on E: Exception do
          begin
            var Shared := False;
            Silent := E is EIPTVUnreachable;
            GStalkerLock.Enter;
            try Shared := StalkerGateFor(Account).Busy > 1; finally GStalkerLock.Leave; end;
            Refused := (E is EIPTVBusy) or (Shared and ((FLastHTTPStatus = 403) or (E is EIPTVUnreachable)));
            // Alone and still no answer: one more try is enough.
            var Again := Refused or ((E is EIPTVUnreachable) and (Attempt = 0));
            if not Again or (Attempt = High(Pauses)) or (Assigned(FIsCurrent) and not FIsCurrent()) then raise;
            if (FLastHTTPStatus >= 301) and (FLastHTTPStatus <= 308) then Refused := False;
          end;
        end;
      finally LeaveStalkerGate(Account, Refused, Silent); end;
      var Until_ := GetTickCount64 + Pauses[Attempt];
      while GetTickCount64 < Until_ do
      begin
        if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
        Sleep(20);
      end;
    end;
    raise EIPTVBusy.Create('The portal is busy.');
  end;
  procedure Authenticate(const RejectedToken:string; AllowTokenFree:Boolean = False);
  var SavedDeadline:UInt64; SavedLimit:Int64; SavedConnect,SavedResponse:Integer;
  begin
    var Digest := THashSHA2.GetHashString(SessionKey);
    var AuthLock := GStalkerAuthLocks[StrToInt('$' + Copy(Digest, 1, 2)) mod Length(GStalkerAuthLocks)];
    var LockDeadline := GetTickCount64+120000;
    while not AuthLock.TryEnter do
    begin
      if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
      if (GetTickCount64>=LockDeadline) or
        ((FRequestDeadline<>0) and (GetTickCount64>=FRequestDeadline)) then
        raise EAbort.Create('Portal discovery time limit exceeded.');
      Sleep(25);
    end;
    SavedDeadline := FRequestDeadline; SavedLimit := FResponseLimit;
    SavedConnect := HTTP.ConnectionTimeout; SavedResponse := HTTP.ResponseTimeout;
    try
      if FRequestDeadline=0 then FRequestDeadline := GetTickCount64+120000;
      FResponseLimit := 512*1024;
      HTTP.ConnectionTimeout := 10000; HTTP.ResponseTimeout := 25000;
      if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
      if TryGetStalkerSession(SessionKey,Session) and
        ((Session.TokenFree and AllowTokenFree) or
          (not Session.TokenFree and (Session.Token<>RejectedToken))) then
      begin
        Token := Session.Token;
        if Session.TokenFree then HTTP.CustomHeaders['Authorization'] := ''
        else HTTP.CustomHeaders['Authorization'] := 'Bearer '+Token;
        Exit;
      end;
      Session := Default(TStalkerSession); Token := '';
      Session.Portal := FURL; Session.MAC := Trim(FMAC); Session.Endpoint := Endpoint;
      Session.Base := Base; Session.ProfileIdentity := ProfileIdentity;
      HTTP.CustomHeaders['Authorization'] := '';
      if AllowTokenFree then
      begin
        // Classify behavior, not the portal.php/server/load.php filename.
        // Only positive structured data proves token-free operation. An auth
        // denial goes to the real handshake and can never weaken that mode.
        try
          var Probe := FetchResponse('type=itv&action=get_genres');
          try
            var Genres := Probe.FindValue('js');
            if (Genres is TJSONArray) and (TJSONArray(Genres).Count>0) then
              for var Genre in TJSONArray(Genres) do
                if (Genre is TJSONObject) and (ProviderJSONText(Genre,'id')<>'') and
                  (ProviderJSONText(Genre,'title',ProviderJSONText(Genre,'name'))<>'') then
                begin
                  Session.TokenFree := True; Session.ExpiresTick := GetTickCount64+10*60*1000;
                  if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
                  SaveStalkerSession(SessionKey,Session); Exit;
                end;
          finally Probe.Free; end;
        except
          on E:EAbort do raise;
          on E:EIPTVAuthorization do ; // Auth-required: perform the real flow.
          on E:EIPTVEndpoint do ; // A VOD-only endpoint may still authenticate.
          on E:EIPTVUnreachable do raise; // The host is silent: other paths would be too.
          on E:EIPTVBusy do raise;
          on E:Exception do raise EIPTVEndpoint.Create('Portal classification unavailable.');
        end;
      end;
      var Handshake := FetchResponse('type=stb&action=handshake&token=&prehash='+
        THashSHA1.GetHashString(UpperCase(Trim(FMAC))));
      try Token := PortalText(Handshake,'js.token'); finally Handshake.Free; end;
      if (Token='') or (Length(Token)>4096) or TRegEx.IsMatch(Token,'[\x00-\x20\x7F]') then
        raise EIPTVEndpoint.Create('The portal handshake returned an invalid token.');
      HTTP.CustomHeaders['Authorization'] := 'Bearer ' + Token;
      // The fields a MAG box always sends; many portals keep the films and
      // series closed, or refuse the account, when the model is missing.
      var ProfileQuery := 'type=stb&action=get_profile&hd=1&num_banks=2&stb_type=MAG250&client_type=STB'+
        '&image_version=218&video_out=hdmi&hw_version=1.7-BD-00&not_valid_token=0'+
        '&ver='+EncodeProviderComponent('ImageDescription: 0.2.18-r14-pub-250; ImageDate: Fri Jan 15 15:20:44 EET 2016; '+
          'PORTAL version: 5.6.1; API Version: JS API version: 328; STB API version: 134; Player Engine version: 0x566');
      if Profile.Serial<>'' then ProfileQuery := ProfileQuery+'&sn='+EncodeProviderComponent(Profile.Serial);
      if Profile.DeviceID<>'' then ProfileQuery := ProfileQuery+'&device_id='+EncodeProviderComponent(Profile.DeviceID);
      if Profile.DeviceID2<>'' then ProfileQuery := ProfileQuery+'&device_id2='+EncodeProviderComponent(Profile.DeviceID2);
      if Profile.Signature<>'' then ProfileQuery := ProfileQuery+'&signature='+EncodeProviderComponent(Profile.Signature);
      var DeviceProfile := FetchResponse(ProfileQuery);
      try
        if ProviderJSONText(DeviceProfile,'js.status')='2' then
        begin
          if (Profile.Login='') or (Profile.Password='') then
            raise EIPTVAuthorization.Create('Source authorization failed.');
          var LoginQuery := 'type=stb&action=do_auth&login='+EncodeProviderComponent(Profile.Login)+
            '&password='+EncodeProviderComponent(Profile.Password);
          if Profile.DeviceID<>'' then LoginQuery := LoginQuery+'&device_id='+EncodeProviderComponent(Profile.DeviceID);
          if Profile.DeviceID2<>'' then LoginQuery := LoginQuery+'&device_id2='+EncodeProviderComponent(Profile.DeviceID2);
          var LoginReply := FetchResponse(LoginQuery);
          try
            if ProviderJSONText(LoginReply,'js')<>'true' then
              raise EIPTVAuthorization.Create('Source authorization failed.');
          finally LoginReply.Free; end;
          FreeAndNil(DeviceProfile);
          DeviceProfile := FetchResponse(ProfileQuery+'&auth_second_step=1');
        end;
        var Status := ProviderJSONText(DeviceProfile,'js.status');
        if not (DeviceProfile.FindValue('js') is TJSONObject) or (Status='1') or (Status='2') or
          (ProviderJSONText(DeviceProfile,'js.error')<>'') then
          raise EIPTVAuthorization.Create('Source authorization failed.');
        Session.WatchdogIntervalMS := Cardinal(EnsureRange(
          StrToIntDef(ProviderJSONText(DeviceProfile,'js.watchdog_timeout'),120),30,3600))*1000;
        var Jitter := EnsureRange(StrToIntDef(ProviderJSONText(DeviceProfile,'js.timeslot'),0),0,30);
        Session.NextWatchdogTick := GetTickCount64+Session.WatchdogIntervalMS+Cardinal(Jitter)*1000;
      finally DeviceProfile.Free; end;
      if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
      Session.Token := Token; Session.ExpiresTick := GetTickCount64+10*60*1000;
      var Current:TFunc<Boolean> := function:Boolean begin Result := not Assigned(FIsCurrent) or FIsCurrent(); end;
      SendStalkerWatchdog(Session,True,Current);
      Current := nil;
      if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
      SaveStalkerSession(SessionKey,Session);
    finally
      FRequestDeadline := SavedDeadline; FResponseLimit := SavedLimit;
      HTTP.ConnectionTimeout := SavedConnect; HTTP.ResponseTimeout := SavedResponse;
      AuthLock.Leave;
    end;
  end;

  function Fetch(const Query: string): TJSONValue;
  begin
    try
      Result := FetchResponse(Query);
    except
      if ((FLastHTTPStatus <> 401) and (FLastHTTPStatus <> 403)) or Reauthenticated or
         (Assigned(FIsCurrent) and not FIsCurrent()) then raise;
      Reauthenticated := True;
      Authenticate(Token);
      Result := FetchResponse(Query);
    end;
  end;

  function ArchiveDayRows:TJSONObject;
  var Rows:TJSONArray;Seen:TDictionary<string,Boolean>;
  begin
    Result:=TJSONObject.Create;Rows:=TJSONArray.Create;Seen:=TDictionary<string,Boolean>.Create;
    Result.AddPair('epg_listings',Rows);
    try
      try
        var DayStart:=(FArchiveStart div 86400)*86400;
        // Classic portals interpret date in their own calendar timezone. Query
        // adjacent provider dates and retain exact UTC timestamps, rather than
        // guessing a timezone or losing programmes around midnight.
        for var DayOffset:=-1 to 1 do
        begin
          var DateText:=FormatDateTime('yyyy-mm-dd',UnixToDateTime(DayStart,True)+DayOffset);
          var DaySeen:=0;var Complete:=False;
          for var Page:=1 to 32 do
          begin
            var Reply:=Fetch('type=epg&action=get_simple_data_table&ch_id='+
              EncodeProviderComponent(FArchiveChannel)+'&date='+DateText+'&p='+IntToStr(Page));
            try
              var PageRows:=Reply.FindValue('js.data');
              if not (PageRows is TJSONArray) then raise EIPTVUnsupported.Create('Archive guide endpoint is unsupported.');
              var Added:=0;
              for var Row in TJSONArray(PageRows) do
              begin
                var ID:=ProviderJSONText(Row,'id');
                if not TRegEx.IsMatch(ID,'\A[0-9]{1,20}\z') then Continue;
                var SeenKey:=DateText+'/'+ID;if Seen.ContainsKey(SeenKey) then Continue;
                var Channel:=ProviderJSONText(Row,'ch_id',FArchiveChannel);
                if Channel<>FArchiveChannel then Continue;
                var Starts:=StrToInt64Def(ProviderJSONText(Row,'start_timestamp'),0);
                var Ends:=StrToInt64Def(ProviderJSONText(Row,'stop_timestamp'),0);
                if (Starts<=0) or (Ends<=Starts) or (Ends-Starts>86400) then Continue;
                Seen.Add(SeenKey,True);Inc(Added);Inc(DaySeen);
                if Seen.Count>4096 then raise EConvertError.Create('Archive guide row limit exceeded.');
                var Mark:=LowerCase(ProviderJSONText(Row,'mark_archive'));
                if (Starts>=DayStart) and (Starts<DayStart+86400) and
                  ((Mark='1') or (Mark='true')) and not Seen.ContainsKey('emit/'+ID) then
                begin Rows.AddElement(Row.Clone as TJSONValue);Seen.Add('emit/'+ID,True);end;
              end;
              var Total:=StrToIntDef(ProviderJSONText(Reply,'js.total_items'),-1);
              if (TJSONArray(PageRows).Count=0) or ((Total>=0) and (DaySeen>=Total)) then
              begin Complete:=True;Break;end;
              if Added=0 then raise EConvertError.Create('Archive guide repeated a page.');
            finally Reply.Free;end;
          end;
          if not Complete then raise EConvertError.Create('Archive guide page limit exceeded.');
        end;
      except Result.Free;raise;end;
    finally Seen.Free;end;
  end;
  function FetchCategories(const PortalType: string): TJSONValue;
  var Key: string; Snapshot: TStalkerMetadataSnapshot;
  begin
    Key := THashSHA2.GetHashString(SessionKey+#0+PortalType);
    Snapshot := Default(TStalkerMetadataSnapshot);
    GStalkerLock.Enter;
    try
      if Assigned(GStalkerMetadata) then GStalkerMetadata.TryGetValue(Key,Snapshot);
    finally GStalkerLock.Leave; end;
    if (Snapshot.ExpiresTick>GetTickCount64) and (Snapshot.JsonText<>'') then
    begin
      Result := TJSONObject.ParseJSONValue(Snapshot.JsonText);
      if Assigned(Result) then Exit;
    end;
    if PortalType='itv' then Result := Fetch('type=itv&action=get_genres')
    else Result := Fetch('type='+PortalType+'&action=get_categories');
    if not (Result.FindValue('js') is TJSONArray) then Exit;
    if TJSONArray(Result.FindValue('js')).Count=0 then Exit;
    Snapshot.JsonText := Result.ToJSON;
    if Length(Snapshot.JsonText)>256*1024 then Exit;
    Snapshot.ExpiresTick := GetTickCount64+10*60*1000;
    GStalkerLock.Enter;
    try
      if not Assigned(GStalkerMetadata) then
        GStalkerMetadata := TDictionary<string,TStalkerMetadataSnapshot>.Create;
      if (GStalkerMetadata.Count>=16) and not GStalkerMetadata.ContainsKey(Key) then
      begin
        var OldKey := '';
        var OldTick := High(UInt64);
        for var Pair in GStalkerMetadata do
          if Pair.Value.ExpiresTick<OldTick then
          begin OldKey := Pair.Key; OldTick := Pair.Value.ExpiresTick; end;
        if OldKey<>'' then GStalkerMetadata.Remove(OldKey);
      end;
      GStalkerMetadata.AddOrSetValue(Key,Snapshot);
    finally GStalkerLock.Leave; end;
  end;

  function FetchBulkGuide: TJSONValue;
  var Key: string; Snapshot: TStalkerMetadataSnapshot;
  begin
    Key := THashSHA2.GetHashString(SessionKey+#0+'epg-168');
    var GuideLock := GStalkerGuideLocks[StrToInt('$'+Copy(Key,1,2)) mod Length(GStalkerGuideLocks)];
    while not GuideLock.TryEnter do
    begin
      if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
      Sleep(25);
    end;
    try
      Snapshot := Default(TStalkerMetadataSnapshot);
      GStalkerLock.Enter;
      try
        if Assigned(GStalkerGuides) then GStalkerGuides.TryGetValue(Key,Snapshot);
      finally GStalkerLock.Leave; end;
      if (Snapshot.ExpiresTick>GetTickCount64) and (Snapshot.JsonText<>'') then
      begin
        Result := TJSONObject.ParseJSONValue(Snapshot.JsonText);
        if Assigned(Result) then Exit;
      end;
      Result := Fetch('type=itv&action=get_epg_info&period=168');
      if not (Result.FindValue('js.data') is TJSONObject) and
         not (Result.FindValue('js.data') is TJSONArray) then Exit;
      Snapshot.JsonText := Result.ToJSON;
      // Bounded in-memory cache only; a provider guide can contain every
      // channel. Keep two isolated sources and expire after five minutes.
      if Length(Snapshot.JsonText)>16*1024*1024 then Exit;
      Snapshot.ExpiresTick := GetTickCount64+5*60*1000;
      GStalkerLock.Enter;
      try
        if not Assigned(GStalkerGuides) then
          GStalkerGuides := TDictionary<string,TStalkerMetadataSnapshot>.Create;
        if (GStalkerGuides.Count>=2) and not GStalkerGuides.ContainsKey(Key) then
        begin
          var OldKey := '';
          var OldTick := High(UInt64);
          for var Pair in GStalkerGuides do
            if Pair.Value.ExpiresTick<OldTick then
            begin OldKey := Pair.Key; OldTick := Pair.Value.ExpiresTick; end;
          if OldKey<>'' then GStalkerGuides.Remove(OldKey);
        end;
        GStalkerGuides.AddOrSetValue(Key,Snapshot);
      finally GStalkerLock.Leave; end;
    finally GuideLock.Leave; end;
  end;

  procedure AppendOnDemand(const PortalType, MediaKind: string);
  begin
    var CategoryNames := TDictionary<string,string>.Create;
    var Seen := TDictionary<string,Boolean>.Create;
    var Pending := TDictionary<Integer,IFuture<string>>.Create;
    var LastPrefetch := 0;
    var LastPreviewCount := 0;
    const PrefetchWindow = 5;
    var PortalURL := FURL; var PortalMAC := FMAC; var Alive: TFunc<Boolean> := FIsCurrent;
    var Launch: TProc<Integer> := procedure(Index: Integer)
      begin
        var Query := BuildStalkerCatalogQuery(PortalType, FCategoryID, Index, FSearchTerm);
        Pending.Add(Index, TTask.Future<string>(function: string
          begin
            Result := '';
            try
              var Worker := TPlaylistRequest.CreateStalker(PortalURL, PortalMAC, '', nil);
              var Request: IPlaylistRequest := Worker;
              Worker.FCatalogType := PortalType;
              Worker.FRawQuery := Query;
              Worker.FIsCurrent := Alive;
              Request.Execute;
              if Request.ErrorText='' then Result := Request.Content;
            except
              Result := '';
            end;
          end));
      end;
    try
      if FCategoryTitle = '' then
      begin
        var Metadata: TJSONValue := nil;
        try
          Metadata := FetchCategories(PortalType);
        except
          // The selected catalogue page remains authoritative. Missing labels
          // must not turn a valid All response into an empty grid.
        end;
        try
          if Assigned(Metadata) and (Metadata.FindValue('js') is TJSONArray) then
          begin
            var CategoryLines := TStringList.Create;
            try
              for var Entry in TJSONArray(Metadata.FindValue('js')) do
              begin
                var CatID := ProviderJSONText(Entry,'id');
                var CatTitle := PortalText(Entry,'title',MediaKind);
                CategoryNames.AddOrSetValue(CatID, CatTitle);
                if (CatID <> '') and (CatID <> '*') and (CatTitle <> '') and not SameText(CatTitle, 'All') then
                  CategoryLines.Add(CatID + #9 + CatTitle);
              end;
              if Assigned(FOnCategories) then FOnCategories(MediaKind, CategoryLines.Text);
            finally
              CategoryLines.Free;
            end;
          end;
        finally Metadata.Free; end;
      end;
      var Page := FStartPage;
      if Page < 1 then Page := 1;
      var ReceivedCount := 0;
      var ExpectedCount := 0;
      var EmptyProgressPages := 0;
      var LastPublish := GetTickCount64;
      // Owner: IPTVnator listed 25,880 channels on the same account, we 12,432
      // (the portal's genre=* pages ran empty at page 889 of ~1,850). Like
      // IPTVnator, ask for the whole live list in one answer first and page
      // only when the portal does not support it.
      var AllChannels: TJSONValue := nil;
      if (PortalType='itv') and ((FCategoryID='') or (FCategoryID='*')) and (FSearchTerm='') and
         (FMaxPages=0) and (FStartPage<=1) and (FCompatibilityLimit>0) then
      begin
        var SavedLimit := FResponseLimit;
        var SavedResponse := HTTP.ResponseTimeout;
        try
          FResponseLimit := 96*Int64(1024)*1024;
          HTTP.ResponseTimeout := 90000;
          try
            AllChannels := Fetch('type=itv&action=get_all_channels');
            var AllRows := AllChannels.FindValue('js.data');
            {$IFDEF QA_HOOK}
            if AllRows is TJSONArray then FTimings := FTimings+'all-rows='+IntToStr(TJSONArray(AllRows).Count)+' '
            else FTimings := FTimings+'all-shape='+Copy(AllChannels.ToJSON,1,120)+' ';
            {$ENDIF}
            if not (AllRows is TJSONArray) or (TJSONArray(AllRows).Count=0) then FreeAndNil(AllChannels);
          except
            on E: Exception do
            begin
              {$IFDEF QA_HOOK}
              FTimings := FTimings+'all-error='+E.ClassName+':'+E.Message+' http='+IntToStr(FLastHTTPStatus)+' ';
              {$ENDIF}
              FreeAndNil(AllChannels);
              if Assigned(FIsCurrent) and not FIsCurrent() then raise;
            end;
          end;
        finally
          FResponseLimit := SavedLimit;
          HTTP.ResponseTimeout := SavedResponse;
        end;
      end;
      try
      repeat
        if Assigned(FIsCurrent) and not FIsCurrent() then Exit;
        var Query := BuildStalkerCatalogQuery(PortalType, FCategoryID, Page,FSearchTerm);
        var Data: TJSONValue := nil;
        var FromAll := AllChannels<>nil;
        if FromAll then begin Data := AllChannels; AllChannels := nil; end
        else if Pending.ContainsKey(Page) then
        begin
          var Text := Pending[Page].Value;
          Pending.Remove(Page);
          if Page+PrefetchWindow<=LastPrefetch then Launch(Page+PrefetchWindow);
          if Text<>'' then Data := TJSONObject.ParseJSONValue(Text);
        end;
        if Data=nil then
        try
          Data := Fetch(Query);
        except
          if Assigned(FIsCurrent) and not FIsCurrent() then Exit;
          if (FStartPage > 0) and (FStartPage = FMaxPages) then raise;
          try
            Data := Fetch(Query);
          except
            // A late page failing must not discard rows already received.
            if (FCompatibilityLimit>0) and (Page>1) and (Seen.Count>0) then
            begin FPartialCatalog := True; Break; end;
            raise;
          end;
        end;
        try
          if not (Data.FindValue('js.data') is TJSONArray) then
            raise EConvertError.Create('The portal returned an invalid catalog page.');
          var Entries := TJSONArray(Data.FindValue('js.data'));
          FPageRows := Entries.Count;
          FPageTotal := StrToIntDef(ProviderJSONText(Data,'js.total_items'),-1);
          if ((Entries.Count>10000) and not FromAll) or (Entries.Count>IPTVStalkerLiveCatalogLimit) or
             (FPageTotal < -1) or (FPageTotal>1000000) then
            raise EConvertError.Create('The portal catalog page exceeds its limits.');
          if (FCompatibilityLimit>0) and (FPageTotal>=0) then
          begin
            // A live portal may add or drop channels during a long load; keep
            // the rows already received and follow the latest advertised total.
            FTotalCount := FPageTotal;
          end;
          if Entries.Count = 0 then
          begin
            // A positive advertised total with an empty first page is not a
            // successful empty catalogue. Later empty pages are classified by
            // the query owner, which knows how many unique rows it has.
            if ((Page = 1) and (FPageTotal > 0)) or
               ((Seen.Count < ExpectedCount) and not ((FCompatibilityLimit>0) and (Seen.Count>0))) then
              raise EConvertError.Create('The portal ended the catalog before its advertised total.');
            if FCompatibilityLimit>0 then
            begin
              if (FTotalCount>=0) and (Seen.Count<>FTotalCount) and (Seen.Count=0) then
                raise EConvertError.Create('The portal ended before its catalog total.');
              FTotalCount := Seen.Count; FPartialCatalog := False;
            end;
            Break;
          end;
          var Added := 0; var PageTruncated := False;
          for var Entry in Entries do
          begin
            if (FCompatibilityLimit>0) and (Seen.Count>=FCompatibilityLimit) then
            begin PageTruncated := True; Break; end;
            var Key := ProviderJSONText(Entry,'id');
            var Title := PortalText(Entry,'name',PortalText(Entry,'o_name'));
            if (Key = '') or (Title = '') or Seen.ContainsKey(Key) or
               (((PortalType='radio') or (PortalType='itv')) and (ProviderJSONText(Entry,'cmd')='')) then Continue;
            if (Length(Key)>512) or (Length(Title)>4096) or
              (Length(ProviderJSONText(Entry,'cmd'))>16384) then Continue;
            Seen.Add(Key, True);
            Inc(Added);
            var Posters := PortalArtworkCandidates(Entry, Base, ['cover', 'poster_url', 'screenshot_uri', 'movie_image', 'info.movie_image', 'logo', 'stream_icon']);
            var Poster := '';
            var Alternatives := '';
            if Length(Posters)>0 then Poster := Posters[0];
            // All URLs originate from the SAME provider record. The complete
            // record is stored only inside the existing DPAPI V3 page cache.
            if Length(Posters)>1 then
              Alternatives := ' artwork-alternates="' + TNetEncoding.URL.Encode(string.Join(#10,Posters)) + '"';
            var GroupTitle: string;
            if PortalType='radio' then GroupTitle := 'Radio'
            else if FCategoryTitle <> '' then
              GroupTitle := FCategoryTitle
            else if not CategoryNames.TryGetValue(ProviderJSONText(Entry,'category_id',ProviderJSONText(Entry,'tv_genre_id')), GroupTitle) then
              GroupTitle := MediaKind;
            var Kind := MediaKind;
            if (PortalType<>'radio') and PortalYes(Entry,'is_series') then Kind := 'Series';
            var Cmd := ProviderJSONText(Entry,'cmd');
            var Synopsis := '';
            if Kind = 'Series' then
            begin
              Synopsis := PortalText(Entry,'description');
              if Synopsis = '' then Synopsis := PortalText(Entry,'plot');
              if Synopsis <> '' then
                Synopsis := ' synopsis="' + TNetEncoding.URL.Encode(Copy(Synopsis, 1, 600)) + '"';
            end;
            var ProviderCategory := ProviderJSONText(Entry,'category_id',ProviderJSONText(Entry,'tv_genre_id')).Trim;
            if (ProviderCategory = '') and (FCategoryID <> '*') then ProviderCategory := FCategoryID;
            var ExplicitSeries := ProviderJSONText(Entry,'series_id');
            if (ExplicitSeries='') and (Kind='Series') then ExplicitSeries := PortalType+'/'+EncodeProviderComponent(Key);
            var MetadataFields := ' series-id="'+CleanPlaylistField(ExplicitSeries)+'"'+
              ' season="'+IntToStr(EnsureRange(StrToIntDef(ProviderJSONText(Entry,'season'),-1),-1,10000))+'"'+
              ' episode="'+IntToStr(EnsureRange(StrToIntDef(ProviderJSONText(Entry,'episode_num',
                ProviderJSONText(Entry,'episode_number')),-1),-1,100000))+'"'+
              ' tmdb-id="'+IntToStr(Max(0,StrToIntDef(ProviderJSONText(Entry,'tmdb_id'),0)))+'"'+
              ' year="'+IntToStr(EnsureRange(StrToIntDef(ProviderJSONText(Entry,'year'),0),0,9999))+'"';
            var LiveFields := '';
            if PortalType='itv' then
              LiveFields := 'tvg-id="'+CleanPlaylistField(ProviderJSONText(Entry,'xmltv_id'))+'" '+
                'channel-number="'+IntToStr(Max(0,StrToIntDef(ProviderJSONText(Entry,'number'),0)))+'" '+
                'catchup-days="'+IfThen(ProviderJSONText(Entry,'tv_archive')='1',
                  IntToStr(BoundedArchiveDays(ProviderJSONText(Entry,'tv_archive_duration'))),'0')+'" ';
            Output.AppendLine('#EXTINF:-1 '+LiveFields+IfThen(PortalType='radio','radio="true" ','')+'tvg-logo="' + CleanPlaylistField(Poster) +
              '"' + Alternatives + PortalRatingFields(Entry) + Synopsis + MetadataFields +
              ' added-utc="' + IntToStr(ValidAddedUTC(ProviderJSONText(Entry,'added',ProviderJSONText(Entry,'last_modified')))) + '"' +
              ' provider-id="' + PortalType + '/' + TNetEncoding.URL.Encode(Key) +
              '" provider-category="' + TNetEncoding.URL.Encode(ProviderCategory) +
              '" media-kind="' + Kind + '" group-title="' + CleanPlaylistField(GroupTitle) +
              '",' + CleanPlaylistField(Title));
            if PortalType='itv' then Output.AppendLine('stalker-cmd://'+TNetEncoding.URL.Encode(Cmd))
            else if PortalType='radio' then
            begin
              if Cmd<>'' then Output.AppendLine('stalker-cmd://'+TNetEncoding.URL.Encode('radio:'+Cmd));
            end
            else if (Kind = 'Series') or (Cmd = '') then
              Output.AppendLine('stalker-title://' + PortalType + '/' + TNetEncoding.URL.Encode(Key))
            else
              Output.AppendLine('stalker-cmd://' + TNetEncoding.URL.Encode('vod:' + Cmd));
            // The full live list is one catalog (tens of thousands of rows).
            if ((PortalType<>'itv') and (Output.Length>4*1024*1024)) or (Output.Length>48*1024*1024) then
              raise EConvertError.Create('Catalog page text size limit exceeded.');
          end;
          if (FCompatibilityLimit>0) and Assigned(FPreview) and (Seen.Count>=40) and
             ((LastPreviewCount=0) or (Seen.Count-LastPreviewCount>=300)) then
          begin
            // Progressive publication: the list grows while paging continues.
            LastPreviewCount := Seen.Count;
            FPreview(Output.ToString);
          end;
          if FCompatibilityLimit>0 then
          begin
            if (FTotalCount>=0) and (Seen.Count>FTotalCount) then FTotalCount := Seen.Count;
            if Seen.Count>=FCompatibilityLimit then
            begin
              FPartialCatalog := PageTruncated or (FTotalCount<0) or (Seen.Count<FTotalCount);
              Break; // intentional bounded view, not a complete index snapshot
            end;
          end;
          if (Page = FStartPage) and (Added = 0) and (Entries.Count > 0) then
            raise EConvertError.Create('The portal page contained no usable item identities.');
          Inc(ReceivedCount, Entries.Count);
          if Added = 0 then Inc(EmptyProgressPages)
          else EmptyProgressPages := 0;
          var Total := StrToIntDef(ProviderJSONText(Data,'js.total_items'),0);
          if FromAll then
          begin
            // One complete answer: its unique rows are the catalogue.
            Total := Seen.Count; FTotalCount := Seen.Count;
            FPartialCatalog := Seen.Count>=FCompatibilityLimit;
          end;
          if (Page = 1) and (Total > 0) and Assigned(FOnTotal) then FOnTotal(PortalType, Total);
          if (Page = 1) and not FromAll and (FCompatibilityLimit>0) and (PortalType='itv') and
             (Entries.Count>0) and (Total>Entries.Count) and (FMaxPages=0) then
          begin
            // Server pages are small and each costs a round trip; fetch the
            // remaining pages concurrently (bounded window) instead of serially.
            LastPrefetch := (Min(Total,FCompatibilityLimit)+Entries.Count-1) div Entries.Count;
            for var Ahead := 2 to Min(LastPrefetch,1+PrefetchWindow) do Launch(Ahead);
          end;
          if Total > 0 then ExpectedCount := Total;
          if EmptyProgressPages >= 3 then
            raise EConvertError.Create('The portal repeatedly returned duplicate catalog pages.');
          if (ExpectedCount > 0) and (Seen.Count >= ExpectedCount) then Break;
        finally Data.Free; end;
        if Assigned(FOnCatalog) and ((Page = 1) or (GetTickCount64 - LastPublish >= 1000)) then
        begin
          FOnCatalog(Output.ToString);
          LastPublish := GetTickCount64;
          Output.Clear;
          Output.AppendLine('#EXTM3U');
        end;
        if (FMaxPages > 0) and (Page >= FMaxPages) then Break;
        if Page >= 100000 then raise EConvertError.Create('The portal catalog exceeded the page limit.');
        Inc(Page);
      until False;
      finally
        if Assigned(FOnCatalog) and (Output.Length > 9) and
           (not Assigned(FIsCurrent) or FIsCurrent()) then
        begin
          FOnCatalog(Output.ToString);
          Output.Clear;
        end;
      end;
      FTimings := FTimings + Format('%s pages=%d received=%d unique=%d expected=%d ', [PortalType, Page, ReceivedCount, Seen.Count, ExpectedCount]);
    finally
      Pending.Free;
      Seen.Free;
      CategoryNames.Free;
    end;
  end;

begin
  var LinkType := 'itv';
  var EpisodeParam := '';
  if StartsText('episode:', FCommand) then
  begin
    var Separator := PosEx(':', FCommand, 9);
    EpisodeParam := '&series=' + TNetEncoding.URL.Encode(Copy(FCommand, 9, Separator - 9));
    FCommand := 'vod:' + Copy(FCommand, Separator + 1, MaxInt);
  end;
  if StartsText('radio:',FCommand) then
  begin LinkType := 'radio'; Delete(FCommand,1,6); end;
  if StartsText('vod:', FCommand) then
  begin
    LinkType := 'vod';
    Delete(FCommand, 1, 4);
  end;
  Base := Trim(FURL);
  var QueryAt := Pos('?',Base); if QueryAt>0 then Delete(Base,QueryAt,MaxInt);
  QueryAt := Pos('#',Base); if QueryAt>0 then Delete(Base,QueryAt,MaxInt);
  Base := Base.TrimRight(['/']);
  if EndsText('/c', Base) then Delete(Base, Length(Base) - 1, 2);
  if EndsText('.php', Base) then
  begin
    Endpoint := Base;
    Base := Copy(Base,1,LastDelimiter('/',Base)-1);
    if EndsText('/server',Base) then Delete(Base,Length(Base)-6,7);
  end
  else Endpoint := Base + '/server/load.php';
  HTTP.UserAgent := StalkerStreamUserAgent;
  HTTP.CustomHeaders['X-User-Agent'] := 'Model: MAG250; Link: WiFi';
  HTTP.CustomHeaders['Cookie'] := 'mac=' + TNetEncoding.URL.Encode(Trim(FMAC)) +
    '; stb_lang=en; timezone=UTC';
  HTTP.CustomHeaders['Referer'] := Base + '/c/';

  Reauthenticated := False; Link := nil;
  Profile := StalkerProfileFor(FURL,FMAC);
  ProfileIdentity := StalkerProfileIdentity(Profile);
  var Candidates:TArray<string>;
  if Profile.Endpoint<>'' then
  begin
    if not IsSameHTTPOrigin(FURL,Profile.Endpoint) or ContainsStr(Profile.Endpoint,'?') or
      ContainsStr(Profile.Endpoint,'#') then raise EArgumentException.Create('Invalid portal endpoint.');
    Candidates := [Profile.Endpoint];
  end
  else
  begin
    Candidates := [Endpoint];
    if Endpoint<>Base+'/portal.php' then Candidates := Candidates+[Base+'/portal.php'];
    if Endpoint<>Base+'/server/load.php' then Candidates := Candidates+[Base+'/server/load.php'];
    if not EndsText('/stalker_portal',Base) then Candidates := Candidates+[Base+'/stalker_portal/server/load.php'];
    Candidates := Candidates+[Base+'/c/portal.php'];
  end;
  var Connected := False;
  var OldConnect := HTTP.ConnectionTimeout; var OldResponse := HTTP.ResponseTimeout;
  var OldLimit := FResponseLimit;
  FRequestDeadline := GetTickCount64+120000; FResponseLimit := 512*1024;
  HTTP.ConnectionTimeout := 10000; HTTP.ResponseTimeout := 25000;
  try
    for var Candidate in Candidates do
    begin
      if not IsSameHTTPOrigin(FURL,Candidate) then Continue;
      if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
      Endpoint := Candidate; SessionKey := Endpoint+'|'+UpperCase(Trim(FMAC))+ProfileIdentity;
      try
        Authenticate('',True);
        Connected := True;
        if Profile.Endpoint='' then
        begin Profile.Endpoint := Endpoint; ConfigureStalkerProfile(FURL,FMAC,Profile); end;
        Break;
      except on E:EIPTVEndpoint do Continue; end;
    end;
  finally
    HTTP.ConnectionTimeout := OldConnect; HTTP.ResponseTimeout := OldResponse;
    FRequestDeadline := 0; FResponseLimit := OldLimit;
  end;
  if not Connected then raise EConvertError.Create('No compatible portal endpoint was found.');
  if FRawQuery<>'' then
  begin
    FRequestDeadline := GetTickCount64+90000; FResponseLimit := 8*Int64(1024)*1024;
    HTTP.ResponseTimeout := 25000;
    Root := Fetch(FRawQuery);
    try Exit(Root.ToJSON); finally Root.Free; end;
  end;
  if FArchiveChannel<>'' then
  begin
    FRequestDeadline:=GetTickCount64+30000;FResponseLimit:=2*1024*1024;
    var Archive:=ArchiveDayRows;
    try
      if FArchiveBrowse then Exit(Archive.ToJSON);
      var Command:='';
      for var Row in Archive.GetValue<TJSONArray>('epg_listings') do
      begin
        if (StrToInt64Def(ProviderJSONText(Row,'start_timestamp'),0)<>FArchiveStart) or
          (StrToInt64Def(ProviderJSONText(Row,'stop_timestamp'),0)<>FArchiveEnd) then Continue;
        var Mark:=LowerCase(ProviderJSONText(Row,'mark_archive'));
        if (Mark<>'1') and (Mark<>'true') then
          raise EIPTVUnsupported.Create('The portal does not advertise this programme in its archive.');
        Command:='auto /media/'+ProviderJSONText(Row,'id')+'.mpg';Break;
      end;
      if Command='' then raise EIPTVUnsupported.Create('This archive programme is no longer available.');
      // The server validates account, retention and storage permissions. A fresh
      // signed result is used verbatim; no guessed storage/stream URL is built.
      Link:=Fetch('type=tv_archive&action=create_link&cmd='+EncodeStalkerCommand(Command)+
        '&series=&forced_storage=undefined&disable_ad=0&download=0');
      try
        if ProviderJSONText(Link,'js.error')<>'' then
          raise EIPTVUnsupported.Create('The archive link is unavailable.');
        Result:=Trim(ProviderJSONText(Link,'js.cmd'));
        if StartsText('ffmpeg ',Result) then Delete(Result,1,7)
        else if StartsText('ffrt ',Result) then Delete(Result,1,5);
        if not IsHTTPReference(Result) then raise EIPTVUnsupported.Create('The portal did not provide an archive stream.');
        Exit;
      finally Link.Free;Link:=nil;end;
    finally Archive.Free;end;
  end;
  if FCommand <> '' then
  try
    Link := Fetch('type=' + LinkType + '&action=create_link&cmd=' +
      EncodeStalkerCommand(FCommand) + EpisodeParam);
  except
    on E:Exception do
    begin
      if (E is EAbort) or (Assigned(FIsCurrent) and not FIsCurrent()) or (EpisodeParam<>'') then raise;
      // The address the list itself gave is playable without a fresh link.
      Result := PortalStream(FCommand);
      if Result='' then raise;
      Exit;
    end;
  end;
  if FCommand <> '' then
  begin
    try
      Result := StreamPart(PortalText(Link,'js.cmd'));
      if StartsStr('/',Result) then Result := Base+Result
      else if StartsStr('?',Result) and IsHTTPReference(StreamPart(FCommand)) then Result := StreamPart(FCommand)+Result;
      // Some Stalker portals return &stream=& (empty) from create_link when cmd already contains stream=<id>.
      if (Pos('stream=&', Result) > 0) or EndsText('stream=', Result) then
      begin
        var SP := Pos('stream=', FCommand);
        if SP > 0 then
        begin
          var ValStart := SP + 7;
          var ValEnd := PosEx('&', FCommand, ValStart);
          if ValEnd = 0 then ValEnd := Length(FCommand) + 1;
          var StreamVal := Copy(FCommand, ValStart, ValEnd - ValStart);
          if StreamVal <> '' then
          begin
            if Pos('stream=&', Result) > 0 then
              Result := StringReplace(Result, 'stream=&', 'stream=' + StreamVal + '&', [])
            else if EndsText('stream=', Result) then
              Result := Result + StreamVal;
          end;
        end;
      end;
      if not StartsText('http://', Result) and not StartsText('https://', Result) and (EpisodeParam='') then
        Result := PortalStream(FCommand);
      if not StartsText('http://', Result) and not StartsText('https://', Result) then
        raise EConvertError.Create('The portal did not provide a playable stream.');
    finally Link.Free; end;
    Exit;
  end;
  Output := TStringBuilder.Create;
  try
    if FGuideChannelID<>'' then
    begin
      if FGuideFullSchedule then Root := FetchBulkGuide
      else Root := Fetch('type=itv&action=get_short_epg&size=12&ch_id='+TNetEncoding.URL.Encode(FGuideChannelID));
      try Exit(Root.ToJSON); finally Root.Free; end;
    end;
    if FCatalogType <> '' then
    begin
      HTTP.ResponseTimeout := 15000;
      if FTitleID <> '' then
      begin
        Root := Fetch('type=' + FCatalogType + '&action=get_ordered_list&movie_id=' +
          TNetEncoding.URL.Encode(FTitleID) + '&season_id=0&episode_id=0&p=1');
        try
          if not FResolveMovie then
          begin
            var Initial := Root.FindValue('js.data');
            if not (Initial is TJSONArray) then raise EConvertError.Create('Invalid title details.');
            var Total := StrToIntDef(ProviderJSONText(Root,'js.total_items'),-1);
            if (Total < -1) or (Total>100000) then raise EConvertError.Create('Invalid season total.');
            var OutRoot := TJSONObject.Create;
            var Seen := TDictionary<string,Boolean>.Create;
            try
              var Body := TJSONObject.Create;
              OutRoot.AddPair('js',Body);
              Body.AddPair('description',PortalText(Root,'js.description'));
              var AllRows := TJSONArray.Create;
              Body.AddPair('data',AllRows);
              var Page := 1;
              var PageRows := TJSONArray(Initial);
              repeat
                var Before := AllRows.Count;
                for var Row in PageRows do
                begin
                  var RowID := ProviderJSONText(Row,'id');
                  if RowID='' then RowID := THashSHA2.GetHashString(Row.ToJSON);
                  if Seen.ContainsKey(RowID) then Continue;
                  Seen.Add(RowID,True);
                  AllRows.AddElement(Row.Clone as TJSONValue);
                end;
                if (Total>=0) and (AllRows.Count>=Total) then Break;
                if (PageRows.Count=0) and (Total<0) then Break;
                if (AllRows.Count=Before) or (Page>=256) then
                  raise EConvertError.Create('Incomplete season list.');
                Inc(Page);
                var More := Fetch('type='+FCatalogType+'&action=get_ordered_list&movie_id='+
                  TNetEncoding.URL.Encode(FTitleID)+'&season_id=0&episode_id=0&p='+IntToStr(Page));
                // Copy the page into the existing root only after validation.
                if not (More.FindValue('js.data') is TJSONArray) then
                begin More.Free; raise EConvertError.Create('Invalid season page.'); end;
                Root.Free; Root := More;
                PageRows := TJSONArray(Root.FindValue('js.data'));
              until False;
              Body.AddPair('total_items',TJSONNumber.Create(AllRows.Count));
              Exit(OutRoot.ToJSON);
            finally Seen.Free; OutRoot.Free; end;
          end;
          Output.AppendLine('#EXTM3U');
          if Root.FindValue('js.data') is TJSONArray then
            for var Entry in TJSONArray(Root.FindValue('js.data')) do
            begin
              Inc(FPageRows);
              if PortalText(Entry,'id') <> FTitleID then Continue;
              var MovieCommand := PortalText(Entry,'cmd');
              if MovieCommand = '' then Continue;
              Output.AppendLine('#EXTINF:-1 provider-id="' + FCatalogType + '/' +
                TNetEncoding.URL.Encode(FTitleID) + '",' +
                CleanPlaylistField(PortalText(Entry,'name','Movie')));
              Output.AppendLine('stalker-cmd://' + TNetEncoding.URL.Encode('vod:' + MovieCommand));
              Break;
            end;
          Exit(Output.ToString);
        finally
          Root.Free;
        end;
      end;
      if FCategoriesOnly then
      begin
        Root := FetchCategories(FCatalogType);
        try
          if Root.FindValue('js') is TJSONArray then
            for var Entry in TJSONArray(Root.FindValue('js')) do
            begin
              var CatId := PortalText(Entry,'id');
              var CatTitle := PortalText(Entry,'title');
              if (CatId <> '') and (CatId <> '*') and (CatTitle <> '') and not SameText(CatTitle, 'All') then
                Output.AppendLine(CatId + #9 + CatTitle);
            end;
          Exit(Output.ToString);
        finally
          Root.Free;
        end;
      end;
      Output.AppendLine('#EXTM3U');
      if FCatalogType='itv' then AppendOnDemand('itv','Live TV')
      else if FCatalogType = 'vod' then AppendOnDemand('vod', 'Movies / VOD')
      else if FCatalogType='radio' then AppendOnDemand('radio','Live TV')
      else AppendOnDemand('series', 'Series');
      Exit(Output.ToString);
    end;
    raise EInvalidOpException.Create('A portal catalog section is required.');
  finally
    Output.Free;
  end;
end;

function TPlaylistRequest.Finished: Boolean;
begin
  Result := TInterlocked.CompareExchange(FFinished, 0, 0) <> 0;
end;

function TPlaylistRequest.Content: string;
begin
  Result := FContent;
end;

function TPlaylistRequest.Timings: string;
begin
  if Finished then Result := FTimings else Result := '';
end;

function TPlaylistRequest.ErrorText: string;
begin
  Result := FError;
end;

const
  XtreamCacheEntryBytes = 8 * 1024 * 1024;
  XtreamCacheBudget = 64 * 1024 * 1024;
  XtreamCacheVersion = 'typed-xtream-v1';
  XtreamPaths: array[TXtreamSection] of string = ('live', 'movie', 'series');
  XtreamMediaKinds: array[TXtreamSection] of string = ('Live TV','Movies / VOD','Series');

function XtreamPlaybackURL(const Base, Account, Secret, ProviderID, Extension: string;
  Section: TXtreamSection): string;
begin
  var ID := Copy(ProviderID, Length('xtream/' + XtreamPaths[Section] + '/') + 1);
  if Section = xsSeries then Exit('xtream-series://' + ID);
  Result := Base + '/' + XtreamPaths[Section] + '/' + Account + '/' +
    Secret + '/' + ID + '.' + Extension;
end;

function ResolveXtreamLiveURL(const Source,ProviderID:string;
  const Cancel:TFunc<Boolean>):string;
var Connection:TProviderConnection; HTTP:THTTPClient;
begin
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('Playback request cancelled.');
  if not TryParseXtreamSource(Source,Connection) or not StartsStr('xtream/live/',ProviderID) then
    raise EArgumentException.Create('A verified Xtream live identity is required.');
  var ID := Copy(ProviderID,Length('xtream/live/')+1,MaxInt);
  if (Length(ID)>768) or (ID='.') or (ID='..') or
    not TRegEx.IsMatch(ID,'^(?:[a-zA-Z0-9._~-]|%[0-9a-fA-F]{2})+$') then
    raise EArgumentException.Create('Invalid Xtream stream identifier.');
  HTTP := THTTPClient.Create;
  try
    if PrepareXtreamLiveOutput(HTTP,Connection,Cancel)=xrUnauthorized then
      raise EIPTVAuthorization.Create('Source authorization failed.');
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('Playback request cancelled.');
    Result := XtreamPlaybackURL(Connection.BaseURL,Connection.EncodedUsername,
      Connection.EncodedPassword,ProviderID,Connection.OutputFormat,xsLive);
  finally HTTP.Free; end;
end;

function ResolveStoredXtreamLiveURL(const StoredURL,ProviderID:string;
  const Cancel:TFunc<Boolean>):string;
var Connection:TProviderConnection;
begin
  Result := StoredURL;
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('Playback request cancelled.');
  if not StartsStr('xtream/live/',ProviderID) or (Length(StoredURL)>16384) or
    TRegEx.IsMatch(StoredURL,'[\x00-\x20\x7F\\]') then Exit;
  // The caller has already verified the DPAPI locator against the current
  // metadata row. Only the exact native path shape + same provider ID may be
  // rebuilt. Arbitrary playlist URLs and query-bearing signed URLs are kept.
  var Parts := TRegEx.Match(StoredURL,'^(.+)/live/([^/?#]+)/([^/?#]+)/([^/?#]+)\.(ts|m3u8|rtmp)$');
  if not Parts.Success or (ProviderID<>'xtream/live/'+Parts.Groups[4].Value) then Exit;
  var Source := Parts.Groups[1].Value+'/get.php?username='+Parts.Groups[2].Value+
    '&password='+Parts.Groups[3].Value+'&type=m3u_plus&output=ts';
  if not TryParseXtreamSource(Source,Connection) or
    not SameText(Connection.EncodedUsername,Parts.Groups[2].Value) or
    not SameText(Connection.EncodedPassword,Parts.Groups[3].Value) then Exit;
  Result := ResolveXtreamLiveURL(Source,ProviderID,Cancel);
end;

function RestoreXtreamManifest(const Path, Key, Base, Account, Secret: string;
  Section: TXtreamSection; out Items: TArray<TIPTVCatalogItem>;
  GraceSeconds: Integer = 0; const Info:TProc<TIPTVCatalogSyncResult> = nil): Boolean;
begin
  Result := False;
  Items := nil;
  if not TFile.Exists(Path) or (TFile.GetSize(Path) > XtreamCacheEntryBytes) then Exit;
  var Bytes := ProtectCatalogPage(TFile.ReadAllBytes(Path), False, XtreamCacheEntryBytes);
  var Root := TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Bytes));
  try
    if not (Root is TJSONObject) or
       (Root.GetValue<string>('version', '') <> XtreamCacheVersion) or
       (Root.GetValue<string>('key', '') <> Key) or
       (Root.GetValue<Int64>('expires', 0) + GraceSeconds <= DateTimeToUnix(Now, False)) then Exit;
    var Rows := TJSONObject(Root).GetValue('items');
    if not (Rows is TJSONArray) then Exit;
    var Data: TArray<TIPTVCatalogItem>;
    SetLength(Data, Min(TJSONArray(Rows).Count,IPTVCompatibilityCatalogLimit));
    for var I := 0 to High(Data) do
    begin
      var Row := TJSONArray(Rows).Items[I];
      if not (Row is TJSONObject) then Exit;
      Data[I].ProviderID := Row.GetValue<string>('id', '');
      Data[I].ContainerExtension := Row.GetValue<string>('ext', '');
      if not StartsStr('xtream/' + XtreamPaths[Section] + '/', Data[I].ProviderID) or
         not TRegEx.IsMatch(Data[I].ContainerExtension, '^[a-zA-Z0-9]{1,12}$') then Exit;
      Data[I].SeasonNumber := StrToIntDef(ProviderJSONText(Row,'season'),-1);
      Data[I].EpisodeNumber := StrToIntDef(ProviderJSONText(Row,'episode'),-1);
      Data[I].SeriesKey := ProviderJSONText(Row,'series');
      Data[I].TMDBID := Max(0,StrToIntDef(ProviderJSONText(Row,'tmdb'),0));
      Data[I].Year := EnsureRange(StrToIntDef(ProviderJSONText(Row,'year'),0),0,9999);
      Data[I].Name := Row.GetValue<string>('name', '');
      Data[I].Group := Row.GetValue<string>('group', '');
      Data[I].CategoryID := Row.GetValue<string>('category', '');
      Data[I].MediaKind := Row.GetValue<string>('kind', '');
      Data[I].Artwork := Row.GetValue<string>('artwork', '');
      Data[I].TvgID := Row.GetValue<string>('epg', '');
      Data[I].Rating := Row.GetValue<Double>('rating', 0);
      Data[I].RatingSource := Row.GetValue<string>('ratingSource', '');
      Data[I].Synopsis := Row.GetValue<string>('synopsis','');
      var Agent := ''; var Referer := '';
      var Options := TJSONObject(Row).GetValue('playbackOptions');
      if (Options is TJSONArray) and (TJSONArray(Options).Count<=2) then
        for var Option in TJSONArray(Options) do
          if Option is TJSONString then
          begin
            var Text := Option.Value;
            if StartsStr(':http-user-agent=',Text) then
              Agent := Copy(Text,Length(':http-user-agent=')+1,MaxInt)
            else if StartsStr(':http-referrer=',Text) then
              Referer := Copy(Text,Length(':http-referrer=')+1,MaxInt);
          end;
      Data[I].PlaybackOptions := PlaylistPlaybackOptions(Agent,Referer);
      Data[I].Capabilities.ArchiveDays := BoundedArchiveDays(Row.GetValue<string>('archiveDays',''));
      Data[I].Capabilities.Radio := Row.GetValue<Boolean>('radio',False);
      Data[I].Capabilities.ChannelNumber := Max(0,Row.GetValue<Integer>('number',0));
      Data[I].Capabilities.AddedUTC := ValidAddedUTC(ProviderJSONText(Row,'added'));
      if Data[I].Artwork<>'' then Data[I].ArtworkCandidates := [Data[I].Artwork];
      Data[I].StreamURL := XtreamPlaybackURL(Base, Account, Secret, Data[I].ProviderID,
        Data[I].ContainerExtension, Section);
    end;
    Items := Data;
    if Assigned(Info) then
    begin
      var Details := Default(TIPTVCatalogSyncResult); Details.Complete := True; Details.NativeXtream := True;
      Details.Count := Root.GetValue<Int64>('totalCount',-1);
      if (Details.Count<0) and (Length(Items)<IPTVCompatibilityCatalogLimit) then Details.Count := Length(Items);
      Info(Details);
    end;
    Result := True;
  finally
    Root.Free;
  end;
  if Result then
    try TFile.SetLastAccessTimeUtc(Path, TTimeZone.Local.ToUniversalTime(Now)); except end;
end;

procedure TrimCatalogCache(const Directory, Mask, KeepPath: string; Budget: Int64);
begin
    while True do
    begin
      var Total: Int64 := 0;
      var Oldest := '';
      var OldestAccess := MaxDouble;
      for var FileName in TDirectory.GetFiles(Directory, Mask) do
      begin
        Inc(Total, TFile.GetSize(FileName));
        var AccessTime := TFile.GetLastAccessTimeUtc(FileName);
        if (FileName <> KeepPath) and (AccessTime < OldestAccess) then
        begin
          Oldest := FileName;
          OldestAccess := AccessTime;
        end;
      end;
      if (Total <= Budget) or (Oldest = '') then Break;
      TFile.Delete(Oldest);
    end;
end;

procedure WriteXtreamManifest(const Path, Key, EncodedAccount, EncodedSecret: string;
  const Items: TArray<TIPTVCatalogItem>; TotalCount:Int64);
begin
  var Root := TJSONObject.Create;
  try
    Root.AddPair('version', XtreamCacheVersion);
    Root.AddPair('key', Key);
    Root.AddPair('totalCount',TJSONNumber.Create(TotalCount));
    Root.AddPair('expires', TJSONNumber.Create(DateTimeToUnix(Now, False) + 3600));
    var Rows := TJSONArray.Create;
    Root.AddPair('items', Rows);
    for var Item in Items do
    begin
      var Row := TJSONObject.Create;
      Rows.AddElement(Row);
      Row.AddPair('id', Item.ProviderID);
      Row.AddPair('ext', Item.ContainerExtension);
      Row.AddPair('name', Item.Name);
      Row.AddPair('group', Item.Group);
      Row.AddPair('category', Item.CategoryID);
      Row.AddPair('kind', Item.MediaKind);
      Row.AddPair('series',Item.SeriesKey);
      Row.AddPair('season',TJSONNumber.Create(Item.SeasonNumber));
      Row.AddPair('episode',TJSONNumber.Create(Item.EpisodeNumber));
      Row.AddPair('tmdb',TJSONNumber.Create(Item.TMDBID));
      Row.AddPair('year',TJSONNumber.Create(Item.Year));
      // Persist only ordinary provider artwork URLs. Keep signed locators in memory.
      if (Item.Artwork <> '') and not TRegEx.IsMatch(Item.Artwork, '^https?://[^/@?#]+(?:/[^?#]*)?$', [roIgnoreCase]) then
        Row.AddPair('artwork', '')
      else if ContainsText(Item.Artwork, '/' + EncodedAccount + '/' + EncodedSecret + '/') then
        Row.AddPair('artwork', '')
      else
        Row.AddPair('artwork', Item.Artwork);
      Row.AddPair('epg', Item.TvgID);
      Row.AddPair('rating', TJSONNumber.Create(Item.Rating));
      Row.AddPair('ratingSource', Item.RatingSource);
      Row.AddPair('synopsis',Item.Synopsis);
      if Length(Item.PlaybackOptions)>0 then
      begin
        var Options := TJSONArray.Create;
        Row.AddPair('playbackOptions',Options);
        for var Option in Item.PlaybackOptions do Options.Add(Option);
      end;
      Row.AddPair('archiveDays',IntToStr(Item.Capabilities.ArchiveDays));
      Row.AddPair('radio',TJSONBool.Create(Item.Capabilities.Radio));
      Row.AddPair('number',TJSONNumber.Create(Item.Capabilities.ChannelNumber));
      Row.AddPair('added',IntToStr(Item.Capabilities.AddedUTC));
    end;
    var Plain := TEncoding.UTF8.GetBytes(Root.ToJSON);
    if Length(Plain) >= XtreamCacheEntryBytes then Exit;
    var Bytes := ProtectCatalogPage(Plain, True, XtreamCacheEntryBytes);
    if Length(Bytes) = 0 then Exit;
    var Directory := ExtractFileDir(Path);
    TDirectory.CreateDirectory(Directory);
    var ID: TGUID;
    CreateGUID(ID);
    var Temp := Path + GUIDToString(ID) + '.tmp';
    try
      TFile.WriteAllBytes(Temp, Bytes);
      if not MoveFileEx(PChar(Temp), PChar(Path),
        MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then Exit;
    finally
      if TFile.Exists(Temp) then TFile.Delete(Temp);
    end;
    // Touch on read gives an access order independent of the manifest TTL.
    TrimCatalogCache(Directory, '*.manifest', Path, XtreamCacheBudget);
  finally
    Root.Free;
  end;
end;

function TryLoadXtreamItems(Client:THTTPClient; const URL:string; Section:TXtreamSection;
  out Items:TArray<TIPTVCatalogItem>; Refresh:Boolean = False;
  const Cancel:TFunc<Boolean> = nil; const Info:TProc<TIPTVCatalogSyncResult> = nil):Boolean;
var Connection:TProviderConnection; CachePath,CacheKey:string; Output:TList<TIPTVCatalogItem>;
begin
  Result := False; Items := nil;
  if Assigned(Cancel) and Cancel() then Abort;
  if not TryParseXtreamSource(URL,Connection) then Exit;
  CachePath := ''; CacheKey := URL+#0+IntToStr(Ord(Section));
  if Section=xsLive then CacheKey := CacheKey+#0+'output-v2='+GetXtreamOutputPreference(URL);
  CacheKey := THashSHA2.GetHashString(CacheKey);
  try
    CachePath := TPath.Combine(IPTVCacheDirectory(XtreamCacheVersion),CacheKey+'.manifest');
    if not Refresh and RestoreXtreamManifest(CachePath,CacheKey,Connection.BaseURL,
      Connection.EncodedUsername,Connection.EncodedPassword,Section,Items,0,Info) then Exit(True);
  except Items := nil; end;
  Output := TList<TIPTVCatalogItem>.Create;
  try
    var Sync := SyncProviderCatalog(URL,'',XtreamPaths[Section],
      procedure(Batch:TArray<TIPTVCatalogItem>)
      begin
        // The compatibility view is a bounded preview. Complete catalogs are
        // persisted by SyncProviderCatalog consumers and browsed with SQL.
        for var Item in Batch do
        begin
          if Output.Count>=IPTVCompatibilityCatalogLimit then Break;
          var Preview := Item; Preview.Synopsis := Copy(Preview.Synopsis,1,2048);
          Output.Add(Preview);
        end;
      end,Cancel);
    if not Sync.Complete then
    begin
      if Sync.Cancelled or (Assigned(Cancel) and Cancel()) then Abort;
      if Sync.Unsupported then Exit(False);
      if Sync.Error='Source authorization failed.' then raise EIPTVAuthorization.Create(Sync.Error);
      if CachePath<>'' then
        try
          if RestoreXtreamManifest(CachePath,CacheKey,Connection.BaseURL,Connection.EncodedUsername,
            Connection.EncodedPassword,Section,Items,86400,Info) then Exit(True);
        except Items := nil; end;
      raise EConvertError.Create('Xtream catalog unavailable.');
    end;
    Items := Output.ToArray; Result := True;
    if Assigned(Info) then Info(Sync);
    if CachePath<>'' then
      try WriteXtreamManifest(CachePath,CacheKey,Connection.EncodedUsername,Connection.EncodedPassword,Items,Sync.Count);
      except end;
  finally Output.Free; end;
end;

function SyncProviderCatalog(const Source,MAC,Section:string;
  const Publish:TProc<TArray<TIPTVCatalogItem>>; const Cancel:TFunc<Boolean>; ForcePlaylist:Boolean):TIPTVCatalogSyncResult;
var Connection:TProviderConnection; HTTP:THTTPClient; Groups:TDictionary<string,string>;
  Batch:TList<TIPTVCatalogItem>; Stats:TIPTVCatalogSyncResult; Path:string;
  Selected:TXtreamSection; SectionNumber:Integer;
  SeenDB:TSQLiteConnection; SeenInsert:TSQLiteStatement; SeenPath:string;
  Flush:TProc; Add:TProc<TIPTVCatalogItem>;
  procedure SyncStalkerSection(const Kind:string);
  var Total,UniqueCount,PreviousCount,PageNumber:Integer; StartTick:UInt64;
  begin
    Total := -1; UniqueCount := 0; StartTick := GetTickCount64;
    for PageNumber := 1 to 10000 do
    begin
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('Catalog request cancelled.');
      if GetTickCount64-StartTick>30*60*1000 then raise EConvertError.Create('Catalog synchronization time limit exceeded.');
      var Worker := TPlaylistRequest.CreateStalker(Source,MAC,'',nil);
      var Request:IPlaylistRequest := Worker;
      Worker.FCatalogType := Kind; Worker.FCategoryID := '*';
      Worker.FStartPage := PageNumber; Worker.FMaxPages := PageNumber;
      Worker.FIsCurrent := function:Boolean begin Result := not Assigned(Cancel) or not Cancel(); end;
      Request.Execute;
      if Request.ErrorText<>'' then
      begin
        if Request.ErrorText='Source authorization failed.' then raise EIPTVAuthorization.Create(Request.ErrorText);
        raise EConvertError.Create('Stalker catalog page is unavailable.');
      end;
      if Worker.FPageRows>10000 then raise EConvertError.Create('Stalker page size limit exceeded.');
      if Worker.FPageTotal>=0 then
      begin
        if (Total>=0) and (Total<>Worker.FPageTotal) then
          raise EConvertError.Create('Provider catalog changed during synchronization.');
        Total := Worker.FPageTotal;
      end;
      PreviousCount := UniqueCount;
      var IgnoredGuide:string;
      SeenDB.BeginWrite;
      try
        ReadTypedPlaylist(Request.Content,IgnoredGuide,
          procedure(Item:TIPTVCatalogItem)
          begin
            if Item.ProviderID='' then Exit;
            SeenInsert.Reset; SeenInsert.BindText(1,Kind); SeenInsert.BindText(2,Item.ProviderID); SeenInsert.Execute;
            if SeenDB.Changes=0 then Exit;
            Inc(UniqueCount); Add(Item);
          end,Source);
        SeenDB.Commit;
      except SeenDB.Rollback; raise; end;
      if UniqueCount>1000000 then raise EConvertError.Create('Catalog item limit exceeded.');
      if (Total>=0) and (UniqueCount>Total) then raise EConvertError.Create('Provider catalog total is inconsistent.');
      if (Total>=0) and (UniqueCount=Total) then Exit;
      if Worker.FPageRows=0 then
      begin
        if Total>=0 then raise EConvertError.Create('Provider catalog ended before its total.');
        Exit; // valid terminal empty page, no guessed page size
      end;
      if UniqueCount=PreviousCount then raise EConvertError.Create('Provider repeated a catalog page.');
    end;
    raise EConvertError.Create('Provider catalog page limit exceeded.');
  end;
  procedure RequireOK(Reply:TXtreamReply);
  begin
    case Reply of
      xrOK: Exit;
      xrUnauthorized: raise EIPTVAuthorization.Create('Source authorization failed.');
      xrUnsupported: raise EIPTVUnsupported.Create('Provider catalog endpoint is unsupported.');
      xrInvalid: raise EConvertError.Create('Provider catalog is incomplete or invalid.');
    else raise EConvertError.Create('Provider catalog is unavailable.'); end;
  end;
begin
  Stats := Default(TIPTVCatalogSyncResult); Path := ''; SeenPath := ''; SeenDB := nil; SeenInsert := nil;
  if not Assigned(Publish) then
  begin Stats.Error := 'Catalog batch consumer is required.'; Exit(Stats); end;
  HTTP := THTTPClient.Create;
  Groups := TDictionary<string,string>.Create;
  Batch := TList<TIPTVCatalogItem>.Create;
  try
  Flush := procedure
  begin
    if Batch.Count=0 then Exit;
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('Catalog request cancelled.');
    Publish(Batch.ToArray); Batch.Clear;
  end;
  Add := procedure(Item:TIPTVCatalogItem)
  var Value:TIPTVCatalogItem;
  begin
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('Catalog request cancelled.');
    Value := Item;
    if Value.MediaKind='' then
    begin
      var MediaPath := LowerCase(Value.StreamURL.Split(['?','#'],2)[0]);
      if Value.Capabilities.Radio then Value.MediaKind := 'Live TV'
      else if ContainsText(MediaPath,'/series/') or ContainsText(Value.Group,'series') or
        TRegEx.IsMatch(Value.Name,'\bS[0-9]{1,3}E[0-9]{1,3}\b',[roIgnoreCase]) then Value.MediaKind := 'Series'
      else if ContainsText(MediaPath,'/movie/') or EndsText('.mp4',MediaPath) or EndsText('.mkv',MediaPath) or
        EndsText('.avi',MediaPath) or ContainsText(Value.Group,'vod') or ContainsText(Value.Group,'movie') then
        Value.MediaKind := 'Movies / VOD'
      else Value.MediaKind := 'Live TV';
    end;
    Batch.Add(Value); Inc(Stats.Count);
    if Batch.Count>=250 then Flush;
  end;
    try
      HTTP.ConnectionTimeout := 8000; HTTP.ResponseTimeout := 20000;
      if MAC<>'' then
      begin
        ApplyStalkerDeviceProfile(Source,MAC);
        if not ((Section='') or SameText(Section,'all') or SameText(Section,'live') or
          SameText(Section,'movie') or SameText(Section,'series') or SameText(Section,'radio')) then
          raise EArgumentException.Create('Unknown catalog section.');
        TDirectory.CreateDirectory(IPTVCacheDirectory('ingest'));
        SeenPath := TPath.Combine(IPTVCacheDirectory('ingest'),TGUID.NewGuid.ToString+'.seen.db');
        SeenDB := TSQLiteConnection.Create(SeenPath,Cancel); SeenDB.SetTimeLimitMS(0);
        SeenDB.Exec('CREATE TABLE seen(kind TEXT NOT NULL,id TEXT NOT NULL,PRIMARY KEY(kind,id))');
        SeenInsert := SeenDB.Prepare('INSERT OR IGNORE INTO seen(kind,id) VALUES(?,?)');
        for var Kind in TArray<string>.Create('itv','vod','series','radio') do
        begin
          var Alias := Kind;
          if Kind='itv' then Alias := 'live' else if Kind='vod' then Alias := 'movie';
          if Kind='radio' then
          begin if not SameText(Section,'radio') then Continue; end
          else if (Section<>'') and not SameText(Section,'all') and not SameText(Section,Alias) then Continue;
          SyncStalkerSection(Kind);
        end;
      end
      else if not ForcePlaylist and TryParseXtreamSource(Source,Connection) then
      begin
        Stats.NativeXtream := True;
        if not ((Section='') or SameText(Section,'all') or SameText(Section,'live') or
          SameText(Section,'movie') or SameText(Section,'series')) then
          raise EArgumentException.Create('Unknown catalog section.');
        if (Section='') or SameText(Section,'all') or SameText(Section,'live') then
        begin
          // Metadata only, once per account TTL; never download/probe a stream
          // to guess its type. Explicit authorization failures remain terminal.
          if PrepareXtreamLiveOutput(HTTP,Connection,Cancel)=xrUnauthorized then
            raise EIPTVAuthorization.Create('Source authorization failed.');
        end;
        for SectionNumber := Ord(Low(TXtreamSection)) to Ord(High(TXtreamSection)) do
        begin
          Selected := TXtreamSection(SectionNumber);
          if (Section<>'') and not SameText(Section,'all') and
            not SameText(Section,XtreamPaths[Selected]) then Continue;
          Groups.Clear;
          RequireOK(StreamXtreamCatalog(HTTP,Connection,Selected,True,IPTVCacheDirectory('ingest'),
            procedure(Row:TJSONObject)
            begin
              var ID := ProviderJSONText(Row,'category_id');
              if (Length(ID)>256) or (ID='') then Exit;
              if not Groups.ContainsKey(ID) and (Groups.Count>=20000) then
                raise EConvertError.Create('Provider category count limit exceeded.');
              Groups.AddOrSetValue(ID,Copy(ProviderJSONText(Row,'category_name'),1,4096));
            end,Cancel));
          RequireOK(StreamXtreamCatalog(HTTP,Connection,Selected,False,IPTVCacheDirectory('ingest'),
            procedure(Row:TJSONObject)
            begin
              var Item := Default(TIPTVCatalogItem);
              var ID := ProviderJSONText(Row,IfThen(Selected=xsSeries,'series_id','stream_id'));
              Item.Name := Copy(ProviderJSONText(Row,'name'),1,4096);
              if (ID='') or (Length(ID)>256) or (Item.Name='') then Exit;
              Item.CategoryID := Copy(ProviderJSONText(Row,'category_id'),1,256);
              if not Groups.TryGetValue(Item.CategoryID,Item.Group) then Item.Group := XtreamMediaKinds[Selected];
              Item.MediaKind := XtreamMediaKinds[Selected];
              Item.ProviderID := 'xtream/'+XtreamPaths[Selected]+'/'+EncodeProviderComponent(ID);
              Item.TvgID := Copy(ProviderJSONText(Row,'epg_channel_id'),1,512);
              Item.Artwork := PortalArtwork(Row,Connection.BaseURL,['stream_icon','cover','movie_image']);
              Item.ArtworkCandidates := PortalArtworkCandidates(Row,Connection.BaseURL,['stream_icon','cover','movie_image']);
              Item.ContainerExtension := ProviderJSONText(Row,'container_extension');
              if Selected=xsLive then Item.ContainerExtension := Connection.OutputFormat;
              if not TRegEx.IsMatch(Item.ContainerExtension,'^[a-zA-Z0-9]{1,12}$') then Item.ContainerExtension := 'mp4';
              Item.StreamURL := XtreamPlaybackURL(Connection.BaseURL,Connection.EncodedUsername,
                Connection.EncodedPassword,Item.ProviderID,Item.ContainerExtension,Selected);
              Item.Capabilities.AddedUTC := ValidAddedUTC(ProviderJSONText(Row,'added'));
              if Item.Capabilities.AddedUTC=0 then
                Item.Capabilities.AddedUTC := ValidAddedUTC(ProviderJSONText(Row,'last_modified'));
              Item.Capabilities.ChannelNumber := Max(0,StrToIntDef(ProviderJSONText(Row,'num'),0));
              Item.Capabilities.Radio := SameText(ProviderJSONText(Row,'stream_type'),'radio');
              if (Selected=xsLive) and (ProviderJSONText(Row,'tv_archive')='1') then
                Item.Capabilities.ArchiveDays := BoundedArchiveDays(ProviderJSONText(Row,'tv_archive_duration'));
              Item.Synopsis := Copy(ProviderJSONText(Row,'plot'),1,16384);
              Item.TMDBID := Max(0,StrToIntDef(ProviderJSONText(Row,'tmdb_id',ProviderJSONText(Row,'tmdb')),0));
              Item.Year := EnsureRange(StrToIntDef(Copy(ProviderJSONText(Row,'year',ProviderJSONText(Row,'releaseDate')),1,4),0),0,9999);
              Item.SeasonNumber := EnsureRange(StrToIntDef(ProviderJSONText(Row,'season'),-1),-1,10000);
              Item.EpisodeNumber := EnsureRange(StrToIntDef(ProviderJSONText(Row,'episode_num'),-1),-1,100000);
              if Selected=xsSeries then Item.SeriesKey := Item.ProviderID
              else if ProviderJSONText(Row,'series_id')<>'' then
                Item.SeriesKey := 'xtream/series/'+EncodeProviderComponent(ProviderJSONText(Row,'series_id'));
              var Rating := TRegEx.Match(PortalRatingFields(Row),'rating="([^"]+)" rating-source="([^"]+)"');
              if Rating.Success then
              begin
                Item.Rating := StrToFloatDef(Rating.Groups[1].Value,0,TFormatSettings.Invariant);
                Item.RatingSource := Rating.Groups[2].Value;
              end;
              Add(Item);
            end,Cancel));
        end;
      end
      else
      begin
        if IsHTTPReference(Source) then
        begin
          var Status := DownloadProviderFile(HTTP,Source,IPTVCacheDirectory('ingest'),Cancel,Path);
          if (Status=401) or (Status=403) then raise EIPTVAuthorization.Create('Source authorization failed.');
          if Status<>200 then raise EConvertError.Create('Playlist download failed.');
        end
        else
        begin
          if not TFile.Exists(Source) then raise EConvertError.Create('Playlist file is unavailable.');
          if TFile.GetSize(Source)>512*Int64(1024)*1024 then raise EConvertError.Create('Playlist size limit exceeded.');
        end;
        var FilePath := Path; if FilePath='' then FilePath := Source;
        var Input := TFileStream.Create(FilePath,fmOpenRead or fmShareDenyWrite);
        try ReadTypedPlaylistStream(Input,Stats.GuideURL,
          procedure(Item:TIPTVCatalogItem) begin Add(Item); end,Source,Cancel);
        finally Input.Free; end;
      end;
      Flush;
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('Catalog request cancelled.');
      Stats.Complete := True;
    except
      on E:EIPTVAuthorization do Stats.Error := 'Source authorization failed.';
      on E:EIPTVUnsupported do
      begin Stats.Unsupported := True; Stats.Error := 'Provider catalog endpoint is unsupported.'; end;
      on E:Exception do
      begin
        Stats.Cancelled := Assigned(Cancel) and Cancel();
        if Stats.Cancelled then Stats.Error := 'Catalog request cancelled.'
        else Stats.Error := 'Catalog import failed; previous snapshot retained.';
      end;
    end;
  finally
    // These synchronous callbacks share a capture frame: break its method-reference
    // links before freeing the referenced resources. No nested routine is captured.
    Add := nil; Flush := nil;
    SeenInsert.Free; SeenDB.Free;
    if SeenPath<>'' then
      for var Suffix in TArray<string>.Create('','-wal','-shm') do
        if TFile.Exists(SeenPath+Suffix) then TFile.Delete(SeenPath+Suffix);
    Batch.Free; Groups.Free; HTTP.Free;
    if (Path<>'') and TFile.Exists(Path) then TFile.Delete(Path);
  end;
  Result := Stats;
end;

function TPlaylistRequest.HasTypedCatalog: Boolean;
begin
  Result := FTyped;
end;

function TPlaylistRequest.GuideURL:string;
begin Result := FGuideURL; end;

function TPlaylistRequest.PartialCatalog:Boolean;
begin Result := FPartialCatalog; end;

function TPlaylistRequest.TotalCount:Int64;
begin Result := FTotalCount; end;

function TPlaylistRequest.NativeXtream:Boolean;
begin Result := FNativeXtream; end;

function TPlaylistRequest.CatalogItems: TArray<TIPTVCatalogItem>;
begin
  Result := FItems;
end;

procedure LoadXtreamSection(const URL: string; SectionIndex: Integer;
  const Complete: TProc<TArray<TIPTVCatalogItem>, Boolean>; Refresh: Boolean);
begin
  QueueProviderWork(
    procedure
    begin
      var HTTP := THTTPClient.Create;
      var Items: TArray<TIPTVCatalogItem>;
      var OK := False;
      try
        HTTP.HandleRedirects := False;
        HTTP.ConnectionTimeout := 8000;
        HTTP.ResponseTimeout := 20000;
        try
          OK := TryLoadXtreamItems(HTTP, URL, TXtreamSection(SectionIndex), Items, Refresh);
        except
          OK := False;
        end;
      finally
        HTTP.Free;
      end;
      TThread.Queue(nil, TThreadProcedure(procedure begin Complete(Items, OK); end));
    end,
    procedure begin TThread.Queue(nil,TThreadProcedure(procedure begin if Assigned(Complete) then Complete(nil,False); end)); end);
end;

procedure LoadXtreamItemInfo(const URL, ProviderID: string; const OnResult: TProc<string, string, Int64>);
begin
  QueueProviderWork(
    procedure
    begin
      var Synopsis := '';
      var Programme := '';
      var ProgrammeEnds: Int64 := 0;
      try
        var Source: TProviderConnection;
        var SourceValid := TryParseXtreamSource(URL,Source);
        var Item := TRegEx.Match(ProviderID, '^xtream/(movie|live)/([0-9]+)$');
        if SourceValid and Item.Success then
        begin
          var Query := 'get_vod_info&vod_id=';
          var IsMovie := Item.Groups[1].Value = 'movie';
          if not IsMovie then Query := 'get_short_epg&limit=4&stream_id=';
          var HTTP := THTTPClient.Create;
          var Data := TBoundedStream.Create;
          try
            HTTP.HandleRedirects := False;
            HTTP.ConnectionTimeout := 5000;
            HTTP.ResponseTimeout := 10000;
            var Reply := HTTP.Get(Source.BaseURL + '/player_api.php?username=' +
              Source.EncodedUsername + '&password=' + Source.EncodedPassword +
              '&action=' + Query + Item.Groups[2].Value, Data);
            if Reply.StatusCode = 200 then
            begin
              var Bytes: UTF8String;
              SetString(Bytes, PAnsiChar(Data.Memory), Data.Size);
              var Root := TJSONObject.ParseJSONValue(UTF8ToString(Bytes));
              try
                if Root is TJSONObject then
                  if IsMovie then
                  begin
                    Synopsis := Root.GetValue<string>('info.plot', '');
                    if Synopsis = '' then Synopsis := Root.GetValue<string>('info.description', '');
                    if (Synopsis = '') and (GetEnvironmentVariable('VLC_IPTV_TMDB_ENABLED') = '1') then
                    begin
                      var MetadataQuery := Default(TMetadataQuery);
                      MetadataQuery.Kind := mkMovie;
                      MetadataQuery.Title := Root.GetValue<string>('movie_data.name', '');
                      MetadataQuery.Year := StrToIntDef(Copy(Root.GetValue<string>('info.releasedate', ''),1,4),0);
                      MetadataQuery.TMDBID := StrToIntDef(Root.GetValue<string>('info.tmdb_id', ''),0);
                      MetadataQuery.IMDbID := Root.GetValue<string>('info.imdb_id', '');
                      MetadataQuery.Language := GetEnvironmentVariable('VLC_IPTV_TMDB_LANGUAGE');
                      var Details: TMetadataSnapshot;
                      if ResolveMetadata(MetadataQuery, GetEnvironmentVariable('VLC_IPTV_TMDB_READ_TOKEN'), Details) then
                        Synopsis := Details.Overview;
                    end;
                  end
                  else
                  begin
                    var UtcNow := TTimeZone.Local.ToUniversalTime(Now);
                    for var P in ParseProviderProgrammes(Root,True) do
                      if (P.StartUTC<=UtcNow) and (P.EndUTC>UtcNow) then
                      begin
                        Programme := P.Title;
                        ProgrammeEnds := DateTimeToUnix(P.EndUTC,True);
                      end;
                  end;
              finally
                Root.Free;
              end;
            end;
          finally
            Data.Free;
            HTTP.Free;
          end;
        end;
      except
        Synopsis := '';
        Programme := '';
      end;
      TThread.Queue(nil, TThreadProcedure(procedure begin OnResult(Synopsis, Programme, ProgrammeEnds); end));
    end,
    procedure begin TThread.Queue(nil,TThreadProcedure(procedure begin if Assigned(OnResult) then OnResult('','',0); end)); end);
end;

procedure LoadXtreamSeasons(const URL, TitleID: string; const OnResult: TProc<string>);
begin
  QueueProviderWork(
    procedure
    begin
      var Payload := '';
      try
        var Match: TProviderConnection;
        var SourceValid := TryParseXtreamSource(URL,Match);
        if SourceValid then
        begin
          var Base := Match.BaseURL;
          var User := Match.EncodedUsername;
          var Password := Match.EncodedPassword;
          var HTTP := THTTPClient.Create;
          var Data := TBoundedStream.Create;
          try
            HTTP.HandleRedirects := False;
            HTTP.ConnectionTimeout := 5000;
            HTTP.ResponseTimeout := 12000;
            var Reply := HTTP.Get(Base + '/player_api.php?username=' + User + '&password=' +
              Password + '&action=get_series_info&series_id=' + TNetEncoding.URL.Encode(TitleID), Data);
            if Reply.StatusCode = 200 then
            begin
              var Bytes: UTF8String;
              SetString(Bytes, PAnsiChar(Data.Memory), Data.Size);
              var Root := TJSONObject.ParseJSONValue(UTF8ToString(Bytes));
              try
                if Assigned(Root) and (Root.FindValue('episodes') is TJSONObject) then
                begin
                  var Output := TJSONObject.Create;
                  try
                    var Seasons := TJSONArray.Create;
                    var Body := TJSONObject.Create;
                    Output.AddPair('js', Body);
                    Body.AddPair('data', Seasons);
                    Body.AddPair('description', Root.GetValue<string>('info.plot', ''));
                    for var Entry in TJSONObject(Root.FindValue('episodes')) do
                    begin
                      if not (Entry.JsonValue is TJSONArray) then Continue;
                      var Numbers := TJSONArray.Create;
                      var Streams := TJSONArray.Create;
                      var EpisodeIDs := TJSONArray.Create;
                      var SeenEpisodes := TDictionary<string,Boolean>.Create;
                      var Season := TJSONObject.Create;
                      Seasons.AddElement(Season);
                      Season.AddPair('id', Entry.JsonString.Value);
                      Season.AddPair('cmd', 'xtream');
                      Season.AddPair('series', Numbers);
                      Season.AddPair('stream_urls', Streams);
                      Season.AddPair('episode_ids',EpisodeIDs);
                      try
                      for var Item in TJSONArray(Entry.JsonValue) do
                      begin
                        var ID := Item.GetValue<string>('id', '');
                        var Ext := Item.GetValue<string>('container_extension', '');
                        if (ID = '') or SeenEpisodes.ContainsKey(ID) or
                           not TRegEx.IsMatch(Ext, '^[a-zA-Z0-9]{1,12}$') then Continue;
                        SeenEpisodes.Add(ID,True);
                        EpisodeIDs.Add(ID);
                        Numbers.Add(Item.GetValue<string>('episode_num', IntToStr(Numbers.Count+1)));
                        Streams.Add(Base + '/series/' + User + '/' + Password + '/' +
                          TNetEncoding.URL.Encode(ID) + '.' + Ext);
                      end;
                      finally SeenEpisodes.Free; end;
                    end;
                    Payload := Output.ToJSON;
                  finally
                    Output.Free;
                  end;
                end;
              finally
                Root.Free;
              end;
            end;
          finally
            Data.Free;
            HTTP.Free;
          end;
        end;
      except
        Payload := '';
      end;
      TThread.Queue(nil, TThreadProcedure(procedure begin OnResult(Payload); end));
    end,
    procedure begin TThread.Queue(nil,TThreadProcedure(procedure begin if Assigned(OnResult) then OnResult(''); end)); end);
end;

function ReadProviderGuide(const URL,Portal,MAC,ProviderID:string;FullSchedule:Boolean;
  const Cancel:TFunc<Boolean>;out Items:TArray<TProgramme>):Boolean;
begin
  Items:=nil;var OK:=False;
  if Assigned(Cancel) and Cancel() then Exit(False);
try
        if StartsStr('itv/',ProviderID) and (Portal<>'') and (MAC<>'') then
        begin
          var Worker := TPlaylistRequest.CreateStalker(Portal,MAC,'',nil);
          var Request:IPlaylistRequest := Worker;
          var ChannelID := TNetEncoding.URL.Decode(Copy(ProviderID,5,MaxInt));
          Worker.FIsCurrent:=function:Boolean begin Result:=not Assigned(Cancel) or not Cancel();end;
          Worker.FGuideChannelID := ChannelID;
          Worker.FGuideFullSchedule := FullSchedule;
          Request.Execute;
          if Request.ErrorText='' then
          begin
            var Root := TJSONObject.ParseJSONValue(Request.Content);
            try OK := TryParseProviderProgrammes(Root,False,Items,ChannelID);
            finally Root.Free; end;
          end;
          var HasCurrent := False;
          var UtcNow := TTimeZone.Local.ToUniversalTime(Now);
          for var Programme in Items do
            if (Programme.StartUTC<=UtcNow) and (Programme.EndUTC>UtcNow) then
            begin HasCurrent := True; Break; end;
          if FullSchedule and not HasCurrent then
          begin
            // Some portals expose future-only or unsupported bulk EPG.
            // Retain usable bulk slots and fill the current slot from short.
            Worker := TPlaylistRequest.CreateStalker(Portal,MAC,'',nil);
            Request := Worker;
            Worker.FIsCurrent:=function:Boolean begin Result:=not Assigned(Cancel) or not Cancel();end;
          Worker.FGuideChannelID := ChannelID;
            Request.Execute;
            if Request.ErrorText='' then
            begin
              var Root := TJSONObject.ParseJSONValue(Request.Content);
              var ShortItems: TArray<TProgramme>;
              try
                if TryParseProviderProgrammes(Root,False,ShortItems,ChannelID) then
                begin
                  Items := MergeProgrammeSchedules(Items,ShortItems);
                  OK := True;
                end;
              finally Root.Free; end;
            end;
          end;
        end
        else if StartsStr('xtream/live/',ProviderID) then
        begin
          var M: TProviderConnection;
        var SourceValid := TryParseXtreamSource(URL,M);
          var ID := Copy(ProviderID,Length('xtream/live/')+1,MaxInt);
          if SourceValid and TRegEx.IsMatch(ID,'^[0-9]+$') then
          begin
            var HTTP := THTTPClient.Create;
            var Data := TBoundedStream.Create(2*1024*1024,Cancel,GetTickCount64+30000);
            try
              HTTP.HandleRedirects := False;HTTP.OnReceiveData:=Data.Receive;
              HTTP.ConnectionTimeout := 5000; HTTP.ResponseTimeout := 10000;
              var Action := 'get_short_epg&limit=12';
              if FullSchedule then Action := 'get_simple_data_table';
              var Endpoint := M.BaseURL+'/player_api.php?username='+M.EncodedUsername+
                '&password='+M.EncodedPassword+'&stream_id='+ID+'&action=';
              var Reply := HTTP.Get(Endpoint+Action,Data);
              if FullSchedule and ((Reply.StatusCode=404) or (Reply.StatusCode=405)) then
              begin
                Data.Size := 0; Data.Position := 0;
                Reply := HTTP.Get(Endpoint+'get_short_epg&limit=12',Data);
              end;
              if Reply.StatusCode=200 then
              begin
                var Bytes:UTF8String;
                SetString(Bytes,PAnsiChar(Data.Memory),Data.Size);
                var Root := TJSONObject.ParseJSONValue(UTF8ToString(Bytes));
                try
                  Items := ParseProviderProgrammes(Root,True);
                  OK := Assigned(Root) and (Root.FindValue('epg_listings') is TJSONArray);
                finally Root.Free; end;
              end;
            finally HTTP.OnReceiveData:=nil;Data.Free; HTTP.Free; end;
          end;
        end;
      except OK := False; Items := nil; end;
  Result:=OK and (not Assigned(Cancel) or not Cancel());
  if not Result then Items:=nil;
end;

procedure LoadProviderGuide(const URL, Portal, MAC, ProviderID: string; FullSchedule: Boolean;
  const OnResult: TProc<TArray<TProgramme>,Boolean>);
begin
  if not Assigned(OnResult) then Exit;
  QueueProviderWork(
    procedure
    begin
      var Items:TArray<TProgramme>;
      var OK:=ReadProviderGuide(URL,Portal,MAC,ProviderID,FullSchedule,nil,Items);
      TThread.Queue(nil,TThreadProcedure(procedure begin OnResult(Items,OK);end));
    end,
    procedure begin TThread.Queue(nil,TThreadProcedure(procedure begin OnResult(nil,False);end));end);
end;

procedure TPlaylistRequest.Receive(const Sender:TObject; AContentLength,AReadCount:Int64; var Abort:Boolean);
begin
  Abort := (Assigned(FIsCurrent) and not FIsCurrent()) or
    ((FRequestDeadline<>0) and (GetTickCount64>=FRequestDeadline)) or
    (AContentLength>FResponseLimit) or (AReadCount>FResponseLimit);
end;

type
  TIdleClient = record
    Host: string; Client: THTTPClient; Tick: UInt64;
  end;
var GIdleClients: TList<TIdleClient> = nil;

function PortalHost(const URL: string): string;
begin
  try
    var Parts := TURI.Create(URL);
    Result := LowerCase(Parts.Scheme+'://'+Parts.Host)+':'+IntToStr(Parts.Port);
  except Result := ''; end;
end;

// A set-top box keeps its connection to the portal open. A new connection for
// every request is slower and looks like an attack to the portal's firewall.
function TakePortalClient(const Host: string): THTTPClient;
begin
  Result := nil;
  GStalkerLock.Enter;
  try
    if GIdleClients<>nil then
      for var I := GIdleClients.Count-1 downto 0 do
      begin
        var Idle := GIdleClients[I];
        var Old := GetTickCount64-Idle.Tick>40000;
        if not Old and ((Result<>nil) or (Idle.Host<>Host)) then Continue;
        GIdleClients.Delete(I);
        if Old then Idle.Client.Free else Result := Idle.Client;
      end;
  finally GStalkerLock.Leave; end;
  if Result=nil then Result := THTTPClient.Create;
end;

procedure KeepPortalClient(const Host: string; Client: THTTPClient);
begin
  Client.OnReceiveData := nil;
  GStalkerLock.Enter;
  try
    if GIdleClients=nil then GIdleClients := TList<TIdleClient>.Create;
    if (Host<>'') and (GIdleClients.Count<4) then
    begin
      var Idle: TIdleClient;
      Idle.Host := Host; Idle.Client := Client; Idle.Tick := GetTickCount64;
      GIdleClients.Add(Idle); Client := nil;
    end;
  finally GStalkerLock.Leave; end;
  Client.Free;
end;

procedure TPlaylistRequest.Execute;
var HTTP:THTTPClient; Output:TList<TIPTVCatalogItem>;
begin
  var Host := '';
  if FMAC<>'' then
  begin
    Host := PortalHost(FURL); HTTP := TakePortalClient(Host);
    HTTP.AllowCookies := False;
    HTTP.AutomaticDecompression := [THTTPCompressionMethod.GZip, THTTPCompressionMethod.Deflate];
  end
  else HTTP := THTTPClient.Create;
  Output := nil;
  try
    try
      HTTP.ConnectionTimeout := 8000; HTTP.ResponseTimeout := 20000;
      HTTP.HandleRedirects := False; HTTP.OnReceiveData := Receive;
      if Assigned(FIsCurrent) and not FIsCurrent() then Abort;
      if FMAC<>'' then
      begin
        if (FCommand='') and (FCatalogType='') and (FGuideChannelID='') then
        begin
          // Ordinary live browsing uses provider pages and stops promptly. It
          // retains the legacy raw M3U contract; complete indexing is explicit.
          FCatalogType := 'itv'; FCategoryID := '*';
          FCompatibilityLimit := IPTVStalkerLiveCatalogLimit;
          FResponseLimit := 8*Int64(1024)*1024;
        end;
        FContent := StalkerContent(HTTP); Exit;
      end;
      var Cancelled:TFunc<Boolean> := function:Boolean
        begin Result := Assigned(FIsCurrent) and not FIsCurrent(); end;
      FTyped := TryLoadXtreamItems(HTTP,FURL,xsLive,FItems,FRefresh,Cancelled,
        procedure(Details:TIPTVCatalogSyncResult)
        begin FTotalCount := Details.Count; FGuideURL := Details.GuideURL; end);
      if FTyped then
      begin FNativeXtream := True; FPartialCatalog := (FTotalCount<0) or (FTotalCount>Length(FItems)); Exit; end;
      Output := TList<TIPTVCatalogItem>.Create;
      var Details := SyncProviderCatalog(FURL,'','all',
        procedure(Batch:TArray<TIPTVCatalogItem>)
        begin
          for var Item in Batch do
          begin
            if Output.Count>=IPTVCompatibilityCatalogLimit then Break;
            var Preview := Item; Preview.Synopsis := Copy(Preview.Synopsis,1,2048);
            Output.Add(Preview);
          end;
        end,Cancelled,True);
      if not Details.Complete then
      begin
        if Details.Error='Source authorization failed.' then raise EIPTVAuthorization.Create(Details.Error);
        raise EConvertError.Create('Playlist catalog is unavailable.');
      end;
      FItems := Output.ToArray; FTyped := True; FNativeXtream := False; FGuideURL := Details.GuideURL;
      FTotalCount := Details.Count; FPartialCatalog := FTotalCount>Length(FItems);
    except
      on E:EIPTVAuthorization do FError := 'Source authorization failed.';
      on E:EIPTVUnreachable do FError := 'The portal did not answer. Check the address and your internet connection.';
      on E:EIPTVBusy do FError := 'The portal is busy or allows one connection only. Close it on other devices and try again.';
      on E:Exception do FError := 'Unable to load the playlist. Check the address and connection.'
        {$IFDEF QA_HOOK}+' ['+E.ClassName+': '+E.Message+'] '+FTimings{$ENDIF};
    end;
  finally
    Output.Free;
    if (Host<>'') and (FError='') and (FLastHTTPStatus=200) then KeepPortalClient(Host,HTTP) else HTTP.Free;
    TInterlocked.Exchange(FFinished,1);
  end;
end;

function StalkerArchiveRequest(const Portal,MAC,ChannelID:string; StartUTC,EndUTC:Int64;
  Browse:Boolean; const Cancel:TFunc<Boolean>):string;
begin
  if not TRegEx.IsMatch(ChannelID,'\A[0-9]{1,20}\z') or (MAC='') or
    (StartUTC<=0) or (StartUTC>253402214399) then
    raise EArgumentException.Create('A valid archive channel and date are required.');
  if not Browse and ((EndUTC<=StartUTC) or (EndUTC-StartUTC>86400) or
    (EndUTC>DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True))) then
    raise EArgumentException.Create('Archive playback requires a completed programme.');
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('Archive request cancelled.');
  ApplyStalkerDeviceProfile(Portal,MAC);
  var Worker:=TPlaylistRequest.CreateStalker(Portal,MAC,'',nil);
  var Request:IPlaylistRequest:=Worker;
  Worker.FArchiveChannel:=ChannelID;Worker.FArchiveStart:=StartUTC;
  Worker.FArchiveEnd:=EndUTC;Worker.FArchiveBrowse:=Browse;
  Worker.FIsCurrent:=function:Boolean begin Result:=not Assigned(Cancel) or not Cancel();end;
  Request.Execute;
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('Archive request cancelled.');
  if Request.ErrorText<>'' then raise EConvertError.Create(Request.ErrorText);
  Result:=Request.Content;
end;

function ResolveStalkerArchiveURL(const Portal,MAC,ChannelID:string;
  StartUTC,EndUTC:Int64; const Cancel:TFunc<Boolean>):string;
begin Result:=StalkerArchiveRequest(Portal,MAC,ChannelID,StartUTC,EndUTC,False,Cancel);end;

function ReadStalkerArchiveGuide(const Portal,MAC,ChannelID:string; DayUTC:Int64;
  const Cancel:TFunc<Boolean>):string;
begin Result:=StalkerArchiveRequest(Portal,MAC,ChannelID,DayUTC,0,True,Cancel);end;

function ResolveStalkerURL(const Portal,MAC,Command:string; const Cancel:TFunc<Boolean>):string;
begin
  if (Command='') or (MAC='') then raise EArgumentException.Create('A portal, MAC and stream command are required.');
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('Playback request cancelled.');
  ApplyStalkerDeviceProfile(Portal,MAC);
  var Worker := TPlaylistRequest.CreateStalker(Portal,MAC,Command,nil);
  var Request:IPlaylistRequest := Worker;
  Worker.FIsCurrent := function:Boolean begin Result := not Assigned(Cancel) or not Cancel(); end;
  Request.Execute;
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('Playback request cancelled.');
  if Request.ErrorText<>'' then raise EConvertError.Create(Request.ErrorText);
  Result := Request.Content;
  if not IsHTTPReference(Result) then raise EConvertError.Create('The portal did not provide a playable stream.');
end;

procedure CancelStalkerCatalogDownloads;
begin
  CancelIPTVTasks(StalkerCatalogTaskPrefix);
end;

function DownloadStalker(const Portal,MAC,Command:string; const Preview:TProc<string>):IPlaylistRequest;
var Work:IPlaylistRequest;
begin
  var Worker := TPlaylistRequest.CreateStalker(Portal,MAC,Command,Preview);
  Work := Worker; Result := Work;
  var Priority := tpForeground; if Command<>'' then Priority := tpPlayback;
  // Catalog loads are long (a full live list is minutes); they get their own
  // key prefix so a closed or reconnecting IPTV window can cancel them and
  // free the shared provider workers for playback and page requests.
  var TaskKey := 'provider:stalker:'+TGUID.NewGuid.ToString;
  if Command='' then TaskKey := StalkerCatalogTaskPrefix+TGUID.NewGuid.ToString;
  var Token := ScheduleIPTVTask(TaskKey,Priority,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      Worker.FIsCurrent := function:Boolean begin Result := not Cancel.Cancelled; end;
      try ApplyStalkerDeviceProfile(Portal,MAC);
      except
        Worker.FError := 'The saved provider profile could not be read.';
        TInterlocked.Exchange(Worker.FFinished,1); Exit;
      end;
      Work.Execute;
    end);
  if Token=nil then
  begin Worker.FError := 'Provider task queue is busy.'; TInterlocked.Exchange(Worker.FFinished,1); end;
end;

function XtreamPublicationBatchSize(Offset: Integer): Integer;
begin
  if Offset = 0 then Exit(96);
  Result := 512;
end;

function DownloadPlaylist(const URL:string; Refresh:Boolean):IPlaylistRequest;
var Work:IPlaylistRequest;
begin
  var Worker := TPlaylistRequest.Create(URL);
  Work := Worker; Worker.FRefresh := Refresh; Result := Work;
  var Token := ScheduleIPTVTask('provider:playlist:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      Worker.FIsCurrent := function:Boolean begin Result := not Cancel.Cancelled; end;
      Work.Execute;
    end);
  if Token=nil then
  begin Worker.FError := 'Provider task queue is busy.'; TInterlocked.Exchange(Worker.FFinished,1); end;
end;

procedure LoadStalkerOnDemand(const Portal, MAC: string; const OnCatalog: TProc<string>;
  const OnCategories: TProc<string, string>; const OnTotal: TProc<string, Integer>; const OnFinished: TProc<string, Boolean>; const IsCurrent: TFunc<Boolean>);
  procedure Start(const CatalogType: string);
  begin
    QueueProviderWork(
      procedure
      begin
        if not IsCurrent() then Exit;
        var Worker := TPlaylistRequest.CreateStalker(Portal, MAC, '', nil);
        var Request: IPlaylistRequest := Worker;
        Worker.FCatalogType := CatalogType;
        Worker.FOnCategories := OnCategories;
        Worker.FOnTotal := OnTotal;
        Worker.FIsCurrent := IsCurrent;
        Worker.FOnCatalog := OnCatalog;
        Request.Execute;
        if IsCurrent() then
        begin
          if Request.ErrorText = '' then OnCatalog(Request.Content);
          OnFinished(CatalogType, Request.ErrorText = '');
        end;
      end,
    procedure begin if IsCurrent() and Assigned(OnFinished) then OnFinished(CatalogType,False); end);
  end;
begin
  Start('vod');
  Start('series');
end;

procedure LoadStalkerSectionTotals(const Portal, MAC: string;
  const IsCurrent: TFunc<Boolean>; const OnCounts: TProc<string>);
  procedure Probe(const Kind: string);
  begin
    QueueProviderWork(
      procedure
      begin
        if not IsCurrent() then Exit;
        var Worker := TPlaylistRequest.CreateStalker(Portal, MAC, '', nil);
        var Request: IPlaylistRequest := Worker;
        Worker.FCatalogType := Kind;
        Worker.FRawQuery := BuildStalkerCatalogQuery(Kind, '*', 1);
        Worker.FIsCurrent := IsCurrent;
        Request.Execute;
        if not IsCurrent() or (Request.ErrorText<>'') or (Request.Content='') then Exit;
        var Root := TJSONObject.ParseJSONValue(Request.Content);
        try
          var Total := -1;
          if Assigned(Root) then Total := StrToIntDef(ProviderJSONText(Root,'js.total_items'),-1);
          if (Total>=0) and (Total<=1000000) then
            OnCounts(Kind+#9+'*'+#9+IntToStr(Total)+#9+'0');
        finally Root.Free; end;
      end);
  end;
begin
  Probe('vod');
  Probe('series');
end;

procedure LoadStalkerCategories(const Portal, MAC: string;
  const OnCategories: TProc<string, string>; const IsCurrent: TFunc<Boolean>);
  procedure Start(const PortalType, MediaKind: string);
  begin
    // Its own thread: it may have to wait and ask again, and a section
    // without its categories stays closed to the viewer.
    TThread.CreateAnonymousThread(
      procedure
      begin
        for var Attempt := 0 to 3 do
        begin
          if not IsCurrent() then Exit;
          var Worker := TPlaylistRequest.CreateStalker(Portal, MAC, '', nil);
          var Request: IPlaylistRequest := Worker;
          Worker.FCatalogType := PortalType;
          Worker.FCategoriesOnly := True;
          Worker.FIsCurrent := IsCurrent;
          Request.Execute;
          if not IsCurrent() then Exit;
          if Request.ErrorText = '' then
          begin
            if Request.Content <> '' then OnCategories(MediaKind, Request.Content);
            Exit;
          end;
          for var Step := 1 to 20*(Attempt+1) do
          begin
            if not IsCurrent() then Exit;
            Sleep(100);
          end;
        end;
      end).Start;
  end;
begin
  Start('vod', 'Movies / VOD');
  Start('series', 'Series');
end;

procedure LoadStalkerCategoryItems(const Portal, MAC, PortalType, CategoryID, CategoryTitle: string;
  MaxPages: Integer; const OnCatalog: TProc<string>; const IsCurrent: TFunc<Boolean>; const OnFinished: TProc<Boolean>);
begin
  QueueProviderWork(
    procedure
    begin
      if not IsCurrent() then Exit;
      var Worker := TPlaylistRequest.CreateStalker(Portal, MAC, '', nil);
      var Request: IPlaylistRequest := Worker;
      Worker.FCatalogType := PortalType;
      Worker.FCategoryID := CategoryID;
      Worker.FCategoryTitle := CategoryTitle;
      Worker.FMaxPages := MaxPages;
      Worker.FIsCurrent := IsCurrent;
      Worker.FOnCatalog := OnCatalog;
      Request.Execute;
      if IsCurrent() and (Request.ErrorText = '') and (Request.Content <> '') then
        OnCatalog(Request.Content);
      if IsCurrent() and Assigned(OnFinished) then OnFinished(Request.ErrorText = '');
    end,
    procedure begin if IsCurrent() and Assigned(OnFinished) then OnFinished(False); end);
end;

procedure LoadStalkerPage(const Portal, MAC, Kind, CategoryID, CategoryTitle: string; Page: Integer;
  const IsCurrent: TFunc<Boolean>; const OnPage: TStalkerPageResult;
  const OnCached: TProc<string, Integer, Boolean>; const ResolveProviderID: string; const OnArtworkRefresh: TProc<string>;
  const ResolveCategoryID, SearchTerm: string);
begin
  QueueProviderWork(
    procedure
    begin
      if not IsCurrent() then Exit;
      var CacheKey := '';
      var Path := '';
      var EffectivePage := Page;
      var CountPersistable := False;
      if (SearchTerm='') and Assigned(OnCached) and ((Kind = 'series') or (Kind = 'vod')) then
      begin
        // Do not consume a contiguous suffix before revalidating page one.
        // The v2 files remain intact for rollback; never combine their old
        // sort order/locator format with this contract.
        var CacheDirectory := '';
        try CacheDirectory := IPTVCacheDirectory('stalker-catalog-v3'); except end;
        var TestDirectory := GetEnvironmentVariable('VLC_IPTV_PAGE_QA_CACHE');
        if (TestDirectory <> '') and
           (StartsText('http://127.0.0.1:', Portal) or StartsText('http://localhost:', Portal)) then
          CacheDirectory := TestDirectory;
        var Prefix := CatalogCacheContract + #0 + Portal + #0 + MAC + #0 + Kind + #0 + CategoryID + #0;
        // Namespace later pages by the ordered identities of the confirmed first page.
        if (EffectivePage > 1) and (CacheDirectory <> '') then
        begin
          var FirstKey := THashSHA2.GetHashString(Prefix + '1');
          var FirstPath := TPath.Combine(CacheDirectory, FirstKey + '.page');
          try
            if TFile.GetSize(FirstPath) > MaxCatalogCachePageBytes then
              raise EConvertError.Create('Invalid first catalog page');
            var First := TEncoding.UTF8.GetString(ProtectCatalogPage(TFile.ReadAllBytes(FirstPath), False));
            var Body := Copy(First, Length(FirstKey) + 67, MaxInt);
            if not StartsStr(FirstKey + #10 + THashSHA2.GetHashString(Body) + #10, First) then
              raise EConvertError.Create('Invalid first catalog page');
            var Keys := TStringBuilder.Create;
            try
              for var Identifier in TRegEx.Matches(Body, ' provider-id="([^"]+)"') do
                Keys.AppendLine(Identifier.Groups[1].Value);
              Prefix := Prefix + THashSHA2.GetHashString(Keys.ToString) + #0;
            finally
              Keys.Free;
            end;
          except
            CacheDirectory := '';
          end;
        end;
        CacheKey := THashSHA2.GetHashString(Prefix + IntToStr(EffectivePage));
        if CacheDirectory<>'' then Path := TPath.Combine(CacheDirectory,CacheKey+'.page');
        if Path<>'' then
          try
            if TFile.Exists(Path) and (TFile.GetSize(Path) <= MaxCatalogCachePageBytes) and
               (TFile.GetLastWriteTimeUtc(Path) >= TTimeZone.Local.ToUniversalTime(Now) - 7) then
            begin
              var Plain := ProtectCatalogPage(TFile.ReadAllBytes(Path),False);
              var Cached := TEncoding.UTF8.GetString(Plain);
              var Payload := Copy(Cached, Length(CacheKey) + 67, MaxInt);
              if StartsStr(CacheKey + #10 + THashSHA2.GetHashString(Payload) + #10, Cached) and
                 StartsStr('#EXTM3U',Payload) and IsCurrent() then
              begin
                try TFile.SetLastAccessTimeUtc(Path,TTimeZone.Local.ToUniversalTime(Now)); except end;
                if (EffectivePage > 1) and
                   (TFile.GetLastWriteTimeUtc(Path) >= TTimeZone.Local.ToUniversalTime(Now) - 1/24) then
                begin
                  var Matches := TRegEx.Matches(Payload, '(?m)^#EXTINF:');
                  var TotalMatch := TRegEx.Match(Payload, '(?m)^#VLC-PORTAL-TOTAL:(\d+)');
                  var CachedTotal := -1;
                  if TotalMatch.Success then CachedTotal := StrToIntDef(TotalMatch.Groups[1].Value,-1);
                  var PrefixURL := 'stalker-cached://' + IntToStr(EffectivePage) + '/' +
                    TNetEncoding.URL.Encode(CategoryID) + '/';
                  Payload := TRegEx.Replace(Payload, '(?m)^stalker-cached://', PrefixURL);
                  OnPage(Payload,True,Matches.Count,CachedTotal,EffectivePage);
                  Exit;
                end;
                if EffectivePage=1 then OnCached(Payload,1,False);
              end;
            end;
          except
            // Unreadable/corrupt/expired data never prevents the network request.
          end;
      end;
      var Worker := TPlaylistRequest.CreateStalker(Portal, MAC, '', nil);
      var Request: IPlaylistRequest := Worker;
      Worker.FCatalogType := Kind;
      Worker.FSearchTerm := SearchTerm;
      Worker.FCategoryID := CategoryID;
      Worker.FCategoryTitle := CategoryTitle;
      Worker.FStartPage := EffectivePage;
      Worker.FMaxPages := EffectivePage;
      Worker.FIsCurrent := IsCurrent;
      Request.Execute;
      if ResolveProviderID <> '' then
      begin
        var ProviderAttribute := ' provider-id="' + ResolveProviderID + '"';
        var TracePath := GetEnvironmentVariable('VLC_STALKER_RESOLVE_TRACE');
        // A row without a command cannot resolve playback.
        var PlayableRow := TRegEx.Create(TRegEx.Escape(ProviderAttribute) +
          '[^\r\n]*\r?\nstalker-cmd://');
        var Attempts := TArray<Integer>.Create(Page, 0);
        if Page > 1 then Attempts := Attempts + [Page - 1];
        Attempts := Attempts + [Page + 1];
        var MovieCategory := ResolveCategoryID;
        if (MovieCategory <> CategoryID) or
           ((MovieCategory = '') and (CategoryTitle <> '')) then
          Attempts := Attempts + [-1, -2, -3];
        for var Candidate in Attempts do
        begin
          if not IsCurrent() then Exit;
          if (Candidate = 0) and
             ((Kind <> 'vod') or not StartsStr('vod/', ResolveProviderID)) then Continue;
          if (Candidate = -1) and (MovieCategory = '') then
          begin
            // A cached card can be played before the UI receives category metadata.
            Worker := TPlaylistRequest.CreateStalker(Portal, MAC, '', nil);
            Request := Worker;
            Worker.FCatalogType := Kind;
            Worker.FCategoriesOnly := True;
            Worker.FIsCurrent := IsCurrent;
            Request.Execute;
            if not IsCurrent() then Exit;
            for var Line in Request.Content.Split([#13, #10], TStringSplitOptions.ExcludeEmpty) do
            begin
              var Tab := Pos(#9, Line);
              if (Tab > 1) and SameText(Copy(Line, Tab + 1, MaxInt), CategoryTitle) then
              begin
                MovieCategory := Copy(Line, 1, Tab - 1);
                Break;
              end;
            end;
            if TracePath <> '' then
              try
                TFile.AppendAllText(TracePath, Format(
                  'id=%s origin=%d category_lookup_http=%d category=%s%s',
                  [ResolveProviderID, Page, Worker.FLastHTTPStatus, MovieCategory, sLineBreak]),
                  TEncoding.UTF8);
              except
                // Diagnostics must not interfere with playback.
              end;
          end;
          if (Candidate < 0) and ((MovieCategory = '') or (MovieCategory = CategoryID)) then Break;
          if Candidate <> Page then
          begin
            Worker := TPlaylistRequest.CreateStalker(Portal, MAC, '', nil);
            Request := Worker;
            Worker.FCatalogType := Kind;
            Worker.FCategoryID := CategoryID;
            Worker.FCategoryTitle := CategoryTitle;
            if Candidate < 0 then Worker.FCategoryID := MovieCategory;
            Worker.FStartPage := Abs(Candidate);
            Worker.FMaxPages := Abs(Candidate);
            Worker.FIsCurrent := IsCurrent;
            if Candidate = 0 then
            begin
              Worker.FResolveMovie := True;
              Worker.FTitleID := TNetEncoding.URL.Decode(Copy(ResolveProviderID, 5, MaxInt));
            end;
            Request.Execute;
          end;
          var Playable := (Request.ErrorText = '') and PlayableRow.IsMatch(Request.Content);
          if TracePath <> '' then
            try
              TFile.AppendAllText(TracePath, Format(
                'id=%s origin=%d attempt=%d category=%s http=%d rows=%d match=%s playable=%s%s',
                [ResolveProviderID, Page, Candidate, Worker.FCategoryID, Worker.FLastHTTPStatus, Worker.FPageRows,
                 BoolToStr(ContainsStr(Request.Content, ProviderAttribute), True),
                 BoolToStr(Playable, True), sLineBreak]), TEncoding.UTF8);
            except
              // Diagnostics must not interfere with playback.
            end;
          if Playable then
          begin
            if IsCurrent() then OnPage(Request.Content, True, Worker.FPageRows, Worker.FPageTotal, EffectivePage);
            Exit;
          end;
        end;
        if IsCurrent() then OnPage('', False, 0, -1, EffectivePage);
        Exit;
      end;
      // A busy or refusing portal answers an empty first page (0 rows, total
      // 0). For a category known to have items that is a failed load: never
      // cache it or count it as 0; the list retries instead of staying empty.
      if (Request.ErrorText = '') and (SearchTerm = '') and (EffectivePage <= 1) and
         (Worker.FPageRows = 0) and (Worker.FPageTotal <= 0) and
         ((Kind = 'vod') or (Kind = 'series')) and
         HasKnownItems(Portal, MAC, Kind, CategoryID) then
      begin
        if IsCurrent() then OnPage('', False, 0, -1, EffectivePage);
        Exit;
      end;
      if (Path <> '') and IsCurrent() and (Request.ErrorText = '') then
        try
          var Records := TStringList.Create;
          try
            Records.Text := Request.Content;
            var Safe := TStringBuilder.Create;
            try
              Safe.AppendLine('#EXTM3U');
              if Worker.FPageTotal>=0 then
                Safe.AppendLine('#VLC-PORTAL-TOTAL:'+IntToStr(Worker.FPageTotal));
              var SafeRows := 0;
              for var Index := 1 to Records.Count - 2 do
                if StartsStr('#EXTINF:', Records[Index]) then
                begin
                  var Provider := TRegEx.Match(Records[Index],
                    ' provider-id="((?:vod|series)/[a-zA-Z0-9._%-]+)"');
                  if not Provider.Success then Continue;
                  var Playback := Records[Index + 1];
                  if Playback <> 'stalker-title://' + Provider.Groups[1].Value then
                  begin
                    if not StartsStr('stalker-cmd://', Playback) then Continue;
                    Playback := 'stalker-cached://' + Provider.Groups[1].Value;
                  end;
                  // Write the metadata and playback reference together, only
                  // after validating both fields. Never emit an orphan EXTINF.
                  // Preserve the real image locator inside the DPAPI-protected
                  // page. Never store the provider playback command here.
                  Safe.AppendLine(Records[Index]);
                  Safe.AppendLine(Playback);
                  Inc(SafeRows);
                end;
              var Bytes := TEncoding.UTF8.GetBytes(CacheKey + #10 + THashSHA2.GetHashString(Safe.ToString) + #10 + Safe.ToString);
              if ((SafeRows > 0) or ((Worker.FPageRows = 0) and (Worker.FPageTotal = 0))) and
                 (Length(Bytes) <= MaxCatalogCachePageBytes) then
              begin
                Bytes := ProtectCatalogPage(Bytes,True);
              end
              else Bytes := nil;
              if Length(Bytes) > 0 then
              begin
                TDirectory.CreateDirectory(ExtractFileDir(Path));
                var Temp := Path + '.' + TGUID.NewGuid.ToString + '.tmp';
                try
                  TFile.WriteAllBytes(Temp, Bytes);
                  if not MoveFileEx(PChar(Temp), PChar(Path),
                    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
                  CountPersistable := Worker.FPageTotal>=SafeRows;
                  try TrimCatalogCache(ExtractFileDir(Path),'*.page',Path,128*Int64(1024)*1024); except end;
                finally
                  if TFile.Exists(Temp) then TFile.Delete(Temp);
                end;
              end;
            finally Safe.Free; end;
          finally Records.Free; end;
        except
          // The network result remains usable if the cache cannot be written.
        end;
      if IsCurrent() then
      begin
        var Trace := GetEnvironmentVariable('VLC_IPTV_CATALOG_TRACE');
        if Trace <> '' then
          try
            var Scope := IfThen(CategoryID='', 'all', 'category');
            var ValidRows := 0;
            for var Line in Request.Content.Split([#10]) do
              if StartsStr('#EXTINF:',Line) then Inc(ValidRows);
            GStalkerLock.Enter;
            try
              TFile.AppendAllText(Trace,Format('%s,%s,%d,%d,%d,%d,%d,%s%s',
                [Kind,Scope,EffectivePage,Worker.FLastHTTPStatus,Worker.FPageRows,
                 ValidRows,Worker.FPageTotal,BoolToStr(Request.ErrorText='',True),sLineBreak]),TEncoding.UTF8);
            finally GStalkerLock.Leave; end;
          except
            // Diagnostics cannot affect catalog delivery.
          end;
        OnPage(Request.Content, Request.ErrorText = '', Worker.FPageRows, Worker.FPageTotal, EffectivePage);
        // Count-index I/O follows publication, so it does not block first cards.
        if CountPersistable and IsCurrent() then
          SaveCountSummary(Portal,MAC,Kind,CategoryID,Worker.FPageTotal);
      end;
    end,
    procedure begin if IsCurrent() and Assigned(OnPage) then OnPage('',False,0,-1,Page); end);
end;
procedure LoadStalkerSeasons(const Portal, MAC, PortalType, TitleID: string;
  const OnResult: TProc<string>);
begin
  QueueProviderWork(
    procedure
    begin
      var Worker := TPlaylistRequest.CreateStalker(Portal, MAC, '', nil);
      var Request: IPlaylistRequest := Worker;
      Worker.FCatalogType := PortalType;
      Worker.FTitleID := TitleID;
      Request.Execute;
      TThread.Queue(nil, TThreadProcedure(procedure begin OnResult(Request.Content); end));
    end,
    procedure begin if Assigned(OnResult) then OnResult(''); end);
end;

initialization
  GStalkerLock := TCriticalSection.Create;
  for var Index := Low(GStalkerGuideLocks) to High(GStalkerGuideLocks) do
    GStalkerGuideLocks[Index] := TCriticalSection.Create;
  for var Index := Low(GStalkerAuthLocks) to High(GStalkerAuthLocks) do
    GStalkerAuthLocks[Index] := TCriticalSection.Create;
  GStalkerCountLock := TCriticalSection.Create;

finalization
  if GIdleClients<>nil then
    for var Idle in GIdleClients do Idle.Client.Free;
  FreeAndNil(GIdleClients);
  FreeAndNil(GStalkerGuides);
  for var Index := Low(GStalkerGuideLocks) to High(GStalkerGuideLocks) do
    FreeAndNil(GStalkerGuideLocks[Index]);
  FreeAndNil(GStalkerMetadata);
  FreeAndNil(GStalkerCountLock);
  FreeAndNil(GStalkerSessions);
  FreeAndNil(GStalkerGates);
  FreeAndNil(GStalkerMoves);
  FreeAndNil(GStalkerLock);
  for var Index := Low(GStalkerAuthLocks) to High(GStalkerAuthLocks) do
    FreeAndNil(GStalkerAuthLocks[Index]);

end.
