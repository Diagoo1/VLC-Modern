unit ListenBrainz;

{ ListenBrainz listen submission (https://listenbrainz.org, free and open).
  - Network work runs on one background thread; the UI thread only enqueues.
  - Finished listens are written to a JSON-lines queue file first, so nothing is
    lost while offline or when the player closes; the queue is sent in batches.
  - "playing now" is best effort and never queued.
  - The token is held in memory only; callers store it DPAPI-protected.
  - A test server may be used through VLCM_LISTENBRAINZ_URL, but only http on
    localhost/127.0.0.1 or https anywhere. }

interface

uses System.SysUtils, System.Classes, System.SyncObjs, System.Generics.Collections;

type
  TListenInfo = record
    Artist, Title, Release: string;
    DurationMs: Int64;
    ListenedAt: Int64; // unix seconds; 0 for "playing now"
  end;

  TListenBrainzStatus = (lbsIdle, lbsOk, lbsOffline, lbsBadToken);

  TListenBrainzState = class
  public
    Lock: TCriticalSection;
    Wake: TEvent;
    Stop: Boolean;
    Token, QueueFile: string;
    Queue: TList<string>;  // one JSON listen object per entry
    Now: string;           // pending playing_now payload object, '' = none
    Status: TListenBrainzStatus;
    Refs: Integer;
    constructor Create;
    destructor Destroy; override;
    procedure Release;
    procedure SaveQueueLocked;
  end;

  TListenBrainz = class
  private
    FState: TListenBrainzState;
    FThreadHandle: THandle; // own duplicate: the thread frees itself
  public
    constructor Create(const QueueFile: string);
    destructor Destroy; override;
    procedure SetToken(const Token: string);
    procedure NowPlaying(const Info: TListenInfo);
    procedure Submit(const Info: TListenInfo);
    function Status: TListenBrainzStatus;
    function PendingCount: Integer;
  end;

// Checks a user token (blocking, call from a worker). Returns '' when invalid,
// otherwise the ListenBrainz user name. Raises on network failure.
function ValidateListenBrainzToken(const Token: string): string;
function ListenBrainzApiBase: string;
function UnixNow: Int64;
// True once a listen counts (ListenBrainz/Last.fm rule): track >= 30 s and
// played for half of it or 4 minutes, whichever comes first.
function ListenQualifies(PlayedMs, DurationMs: Int64): Boolean;

implementation

uses System.IOUtils, System.JSON, System.Net.HttpClient, System.Net.URLClient,
  System.DateUtils, System.Math, Winapi.Windows;

const
  MaxBatch = 50;
  MaxQueued = 5000;

type

  TListenBrainzThread = class(TThread)
  private
    FState: TListenBrainzState;
  protected
    procedure Execute; override;
  public
    constructor Create(State: TListenBrainzState);
  end;

function UnixNow: Int64;
begin
  Result := DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now));
end;

function ListenQualifies(PlayedMs, DurationMs: Int64): Boolean;
begin
  Result := (DurationMs >= 30000) and (PlayedMs >= Min(DurationMs div 2, Int64(240000)));
end;

function ListenBrainzApiBase: string;
begin
  Result := 'https://api.listenbrainz.org';
  var Custom := GetEnvironmentVariable('VLCM_LISTENBRAINZ_URL').TrimRight(['/']);
  if Custom = '' then Exit;
  var L := LowerCase(Custom);
  if L.StartsWith('https://') or L.StartsWith('http://127.0.0.1:') or L.StartsWith('http://localhost:') then
    Result := Custom;
end;

function NewClient: THTTPClient;
begin
  Result := THTTPClient.Create;
  Result.ConnectionTimeout := 4000;
  Result.ResponseTimeout := 8000;
  Result.SecureProtocols := [THTTPSecureProtocol.TLS12];
  Result.HandleRedirects := False;
  Result.UserAgent := 'VLCModern';
end;

function ValidateListenBrainzToken(const Token: string): string;
begin
  Result := '';
  if Trim(Token) = '' then Exit;
  var Client := NewClient;
  try
    var Resp := Client.Get(ListenBrainzApiBase + '/1/validate-token',
      nil, [TNetHeader.Create('Authorization', 'Token ' + Trim(Token))]);
    if Resp.StatusCode = 401 then Exit;
    if Resp.StatusCode <> 200 then raise Exception.CreateFmt('HTTP %d', [Resp.StatusCode]);
    var J := TJSONObject.ParseJSONValue(Resp.ContentAsString(TEncoding.UTF8));
    try
      if (J is TJSONObject) and (TJSONObject(J).GetValue<Boolean>('valid', False)) then
        Result := TJSONObject(J).GetValue<string>('user_name', '?');
    finally J.Free; end;
  finally Client.Free; end;
end;

function ListenJSON(const Info: TListenInfo): string;
begin
  var Meta := TJSONObject.Create;
  var O := TJSONObject.Create;
  try
    Meta.AddPair('artist_name', Info.Artist);
    Meta.AddPair('track_name', Info.Title);
    if Info.Release <> '' then Meta.AddPair('release_name', Info.Release);
    var Extra := TJSONObject.Create;
    Extra.AddPair('media_player', 'VLC Modern');
    Extra.AddPair('submission_client', 'VLC Modern');
    if Info.DurationMs > 0 then Extra.AddPair('duration_ms', TJSONNumber.Create(Info.DurationMs));
    Meta.AddPair('additional_info', Extra);
    if Info.ListenedAt > 0 then O.AddPair('listened_at', TJSONNumber.Create(Info.ListenedAt));
    O.AddPair('track_metadata', Meta);
    Meta := nil;
    Result := O.ToJSON;
  finally
    Meta.Free;
    O.Free;
  end;
end;

function PostListens(Client: THTTPClient; const Auth: TNetHeaders; const ListenType, Payload: string): Integer;
begin
  var Body := TStringStream.Create('{"listen_type":"' + ListenType + '","payload":[' + Payload + ']}', TEncoding.UTF8);
  try Result := Client.Post(ListenBrainzApiBase + '/1/submit-listens', Body, nil, Auth).StatusCode;
  finally Body.Free; end;
end;

{ TListenBrainzState }

constructor TListenBrainzState.Create;
begin
  Lock := TCriticalSection.Create;
  Wake := TEvent.Create(nil, False, False, '');
  Queue := TList<string>.Create;
  Refs := 2; // owner + thread
end;

destructor TListenBrainzState.Destroy;
begin
  Queue.Free; Wake.Free; Lock.Free;
  inherited;
end;

procedure TListenBrainzState.Release;
begin
  if InterlockedDecrement(Refs) = 0 then Free;
end;

procedure TListenBrainzState.SaveQueueLocked;
begin
  if QueueFile = '' then Exit;
  try
    if Queue.Count = 0 then
    begin
      if TFile.Exists(QueueFile) then TFile.Delete(QueueFile);
      Exit;
    end;
    ForceDirectories(ExtractFilePath(QueueFile));
    var Tmp := QueueFile + '.tmp';
    TFile.WriteAllLines(Tmp, Queue.ToArray, TEncoding.UTF8);
    if TFile.Exists(QueueFile) then TFile.Delete(QueueFile);
    TFile.Move(Tmp, QueueFile);
  except
    // A read-only folder only loses offline persistence, never playback.
  end;
end;

{ TListenBrainzThread }

constructor TListenBrainzThread.Create(State: TListenBrainzState);
begin
  FState := State;
  FreeOnTerminate := True;
  inherited Create(True);
end;

procedure TListenBrainzThread.Execute;
var
  Backoff: Cardinal;
  Token, NowJson: string;
  Batch: TArray<string>;
begin
  Backoff := 0;
  try
    while not FState.Stop do
    begin
      if Backoff > 0 then FState.Wake.WaitFor(Backoff) else FState.Wake.WaitFor(INFINITE);
      if FState.Stop then Break;
      FState.Lock.Enter;
      try
        Token := FState.Token;
        NowJson := FState.Now; FState.Now := '';
        Batch := Copy(FState.Queue.ToArray, 0, MaxBatch);
      finally FState.Lock.Leave; end;
      if (Token = '') or ((NowJson = '') and (Length(Batch) = 0)) then begin Backoff := 0; Continue; end;
      try
        var Client := NewClient;
        try
          var Auth: TNetHeaders := [TNetHeader.Create('Authorization', 'Token ' + Token),
            TNetHeader.Create('Content-Type', 'application/json')];
          if NowJson <> '' then PostListens(Client, Auth, 'playing_now', NowJson);
          if Length(Batch) > 0 then
          begin
            var LT := 'import';
            if Length(Batch) = 1 then LT := 'single';
            var Code := PostListens(Client, Auth, LT, string.Join(',', Batch));
            if Code = 401 then
            begin
              FState.Lock.Enter;
              try FState.Status := lbsBadToken; FState.Token := ''; finally FState.Lock.Leave; end;
              Backoff := 0;
              Continue;
            end;
            if (Code = 200) or (Code = 400) then // 400 = a listen ListenBrainz rejects; never retry it forever
            begin
              FState.Lock.Enter;
              try
                FState.Queue.DeleteRange(0, Min(Length(Batch), FState.Queue.Count));
                FState.SaveQueueLocked;
                FState.Status := lbsOk;
                if FState.Queue.Count > 0 then FState.Wake.SetEvent;
              finally FState.Lock.Leave; end;
              Backoff := 0;
            end
            else raise Exception.CreateFmt('HTTP %d', [Code]);
          end;
        finally Client.Free; end;
      except
        FState.Lock.Enter;
        try FState.Status := lbsOffline; finally FState.Lock.Leave; end;
        Backoff := 60000; // retry the queue in a minute
      end;
    end;
  finally
    FState.Release;
  end;
end;

{ TListenBrainz }

constructor TListenBrainz.Create(const QueueFile: string);
begin
  FState := TListenBrainzState.Create;
  FState.QueueFile := QueueFile;
  try
    if (QueueFile <> '') and TFile.Exists(QueueFile) then
      for var Line in TFile.ReadAllLines(QueueFile, TEncoding.UTF8) do
        if Line.Trim.StartsWith('{') and (FState.Queue.Count < MaxQueued) then FState.Queue.Add(Line.Trim);
  except
  end;
  var T := TListenBrainzThread.Create(FState);
  if not DuplicateHandle(GetCurrentProcess, T.Handle, GetCurrentProcess, @FThreadHandle, SYNCHRONIZE, False, 0) then
    FThreadHandle := 0;
  T.Start;
end;

destructor TListenBrainz.Destroy;
begin
  FState.Lock.Enter;
  try FState.Stop := True; finally FState.Lock.Leave; end;
  FState.Wake.SetEvent;
  // A request in flight is bounded by its timeouts; never hold closing for it.
  if FThreadHandle <> 0 then
  begin
    WaitForSingleObject(FThreadHandle, 1500);
    CloseHandle(FThreadHandle);
  end;
  FState.Release;
  inherited;
end;

procedure TListenBrainz.SetToken(const Token: string);
begin
  FState.Lock.Enter;
  try
    FState.Token := Trim(Token);
    FState.Status := lbsIdle;
  finally FState.Lock.Leave; end;
  if Token <> '' then FState.Wake.SetEvent;
end;

procedure TListenBrainz.NowPlaying(const Info: TListenInfo);
begin
  var I := Info; I.ListenedAt := 0;
  FState.Lock.Enter;
  try FState.Now := ListenJSON(I); finally FState.Lock.Leave; end;
  FState.Wake.SetEvent;
end;

procedure TListenBrainz.Submit(const Info: TListenInfo);
begin
  FState.Lock.Enter;
  try
    if FState.Queue.Count >= MaxQueued then FState.Queue.Delete(0);
    FState.Queue.Add(ListenJSON(Info));
    FState.SaveQueueLocked;
  finally FState.Lock.Leave; end;
  FState.Wake.SetEvent;
end;

function TListenBrainz.Status: TListenBrainzStatus;
begin
  FState.Lock.Enter;
  try Result := FState.Status; finally FState.Lock.Leave; end;
end;

function TListenBrainz.PendingCount: Integer;
begin
  FState.Lock.Enter;
  try Result := FState.Queue.Count; finally FState.Lock.Leave; end;
end;

end.
