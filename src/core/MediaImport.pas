unit MediaImport;

interface

uses System.Classes;

type
  IMediaImport = interface
    ['{EF21055A-187E-450B-8BBA-B3AA053D697F}']
    function Finished: Boolean;
    function CopyPaths: TStringList;
    function ErrorText: string;
    procedure Cancel;
    procedure Execute;
  end;

function ImportMedia(const Sources: TStrings): IMediaImport;

implementation

uses System.SysUtils, System.StrUtils, System.IOUtils, System.SyncObjs, System.Math,
  Winapi.Windows, IPTVTaskScheduler;

type
  TMediaImport = class(TInterfacedObject, IMediaImport)
  private
    FSources, FPaths: TStringList;
    FLock: TCriticalSection;
    FTask: IIPTVCancelToken;
    FExecuting: Boolean;
    FDone, FCancelled: Integer;
    FError: string;
    function Stopped: Boolean;
    function CancellationRequested: Boolean;
    procedure SettleQueuedCancellation;
    procedure AttachTask(const Token: IIPTVCancelToken);
    procedure RejectQueue;
    procedure ExecuteWithToken(const Token: IIPTVCancelToken);
    procedure Add(const Source: string; Explicit: Boolean; Depth: Integer);
    procedure ReadPlaylist(const Path: string; Depth: Integer);
  public
    constructor Create(const Sources: TStrings);
    destructor Destroy; override;
    function Finished: Boolean;
    function CopyPaths: TStringList;
    function ErrorText: string;
    procedure Cancel;
    procedure Execute;
  end;

const
  MaximumImportItems = 20000;
  MaximumSourceCharacters = 1024 * 1024;
  MaximumSourceLength = 16384;
  MaximumPlaylistBytes = 16 * 1024 * 1024;

constructor TMediaImport.Create(const Sources: TStrings);
var Characters: Integer; Source: string;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FSources := TStringList.Create;
  FPaths := TStringList.Create;
  Characters := 0;
  if (Sources <> nil) and (Sources.Count > MaximumImportItems) then
    FError := 'The import source list exceeded its item or text-size limit.';
  if Sources <> nil then
    for var I := 0 to Min(Sources.Count, MaximumImportItems) - 1 do
    begin
      Source := Trim(Sources[I]);
      if (Source = '') then Continue;
      if (Length(Source) > MaximumSourceLength) or Source.Contains(#0) or
        Source.Contains(#13) or Source.Contains(#10) then
      begin FError := 'Some invalid media source references were skipped.'; Continue; end;
      if (FSources.Count >= MaximumImportItems) or
        (Length(Source) > MaximumSourceCharacters - Characters) then
      begin FError := 'The import source list exceeded its item or text-size limit.'; Break; end;
      FSources.Add(Source); Inc(Characters, Length(Source));
    end;
  if FSources.Count = 0 then
  begin
    if FError = '' then FError := 'No media sources were supplied.';
    FDone := 1;
  end;
end;

destructor TMediaImport.Destroy;
begin
  // The task closure retains the request while running. The token does not
  // retain the closure/request, so this ownership chain contains no cycle.
  FTask := nil;
  FPaths.Free; FSources.Free; FLock.Free;
  inherited;
end;

procedure TMediaImport.SettleQueuedCancellation;
begin
  // Called under FLock. A cancelled queued entry may be removed by the pool
  // without invoking Work, so its result must also settle on observation.
  if (FDone = 0) and not FExecuting and
    ((TInterlocked.CompareExchange(FCancelled, 0, 0) <> 0) or
     ((FTask <> nil) and FTask.Cancelled)) then
  begin
    FError := 'Media import cancelled.';
    TInterlocked.Exchange(FCancelled, 1);
    FTask := nil; TInterlocked.Exchange(FDone, 1);
  end;
end;

procedure TMediaImport.AttachTask(const Token: IIPTVCancelToken);
begin
  FLock.Enter;
  try
    if FDone = 0 then FTask := Token;
    if TInterlocked.CompareExchange(FCancelled, 0, 0) <> 0 then Token.Cancel;
    SettleQueuedCancellation;
  finally FLock.Leave; end;
end;

procedure TMediaImport.RejectQueue;
begin
  FLock.Enter;
  try
    if FDone <> 0 then Exit;
    if not FExecuting then
    begin
      FError := 'Media import could not be queued. The shared worker pool is busy or closing.';
      FTask := nil; TInterlocked.Exchange(FDone, 1);
    end
    else
    begin
      TInterlocked.Exchange(FCancelled, 1);
      if FTask <> nil then FTask.Cancel;
    end;
  finally FLock.Leave; end;
end;

procedure TMediaImport.Cancel;
var Token: IIPTVCancelToken;
begin
  TInterlocked.Exchange(FCancelled, 1);
  FLock.Enter;
  try
    Token := FTask;
    SettleQueuedCancellation;
    if FDone <> 0 then FError := 'Media import cancelled.';
  finally FLock.Leave; end;
  if Token <> nil then Token.Cancel;
end;

function TMediaImport.CancellationRequested: Boolean;
var Token: IIPTVCancelToken;
begin
  Result := TInterlocked.CompareExchange(FCancelled, 0, 0) <> 0;
  if Result then Exit;
  FLock.Enter;
  try Token := FTask; finally FLock.Leave; end;
  Result := (Token <> nil) and Token.Cancelled;
end;

function TMediaImport.Stopped: Boolean;
begin
  Result := CancellationRequested or (FPaths.Count >= MaximumImportItems);
  if FPaths.Count >= MaximumImportItems then FError := 'Import was limited to 20,000 media items.';
end;

function TMediaImport.Finished: Boolean;
begin
  FLock.Enter;
  try SettleQueuedCancellation; Result := FDone <> 0; finally FLock.Leave; end;
end;

function TMediaImport.CopyPaths: TStringList;
begin
  Result := TStringList.Create;
  FLock.Enter;
  try
    SettleQueuedCancellation;
    // No UI reader sees an array while the worker can still mutate it.
    if (FDone <> 0) and (TInterlocked.CompareExchange(FCancelled, 0, 0) = 0) then
      Result.Assign(FPaths);
  finally FLock.Leave; end;
end;

function TMediaImport.ErrorText: string;
begin
  FLock.Enter;
  try
    SettleQueuedCancellation;
    Result := ''; if FDone <> 0 then Result := FError;
  finally FLock.Leave; end;
end;

procedure TMediaImport.ReadPlaylist(const Path: string; Depth: Integer);
var Lines: TStringList; Ext, Line: string; Position, Offset, Count: Integer;
    Bytes: TBytes; Input: TBytesStream; PlaylistSize: Int64;
begin
  if Stopped or (Depth > 8) then Exit;
  var Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    PlaylistSize := Stream.Size;
    if (PlaylistSize < 0) or (PlaylistSize > MaximumPlaylistBytes) then
      raise EReadError.Create('Playlist exceeds 16 MB.');
    // One opened file and a fixed-size buffer: a growing/replaced playlist
    // cannot bypass a size check performed on an earlier file handle.
    SetLength(Bytes, Integer(PlaylistSize)); Offset := 0;
    while Offset < Length(Bytes) do
    begin
      if Stopped then Exit;
      Count := Stream.Read(Bytes[Offset], Min(65536, Length(Bytes) - Offset));
      if Count <= 0 then raise EReadError.Create('Playlist changed while reading.');
      Inc(Offset, Count);
    end;
  finally Stream.Free; end;
  if Stopped then Exit;
  Lines := TStringList.Create; Input := nil;
  try
    Input := TBytesStream.Create(Bytes);
    try Lines.LoadFromStream(Input, TEncoding.UTF8);
    except Input.Position := 0; Lines.LoadFromStream(Input); end;
    FreeAndNil(Input); Bytes := nil; // do not retain read buffers across nested playlists
    Ext := LowerCase(ExtractFileExt(Path));
    // HLS is a media source, not a list of independent segments/variants.
    for Line in Lines do
    begin
      if Stopped then Exit;
      if StartsText('#EXT-X-', Trim(Line)) then
      begin FPaths.Add(Path); Exit; end;
    end;
    for var RawLine in Lines do
    begin
      if Stopped then Exit;
      Line := Trim(RawLine);
      if (Line = '') or StartsText('#', Line) then Continue;
      if Ext = '.pls' then
      begin
        Position := Pos('=', Line);
        if (Position = 0) or not StartsText('File', Line) then Continue;
        Line := Trim(Copy(Line, Position + 1, MaxInt));
      end;
      if not Line.Contains('://') and not TPath.IsPathRooted(Line) then
        Line := TPath.GetFullPath(ExtractFilePath(Path) + Line);
      Add(Line, True, Depth + 1);
    end;
  finally Input.Free; Lines.Free; end;
end;

procedure TMediaImport.Add(const Source: string; Explicit: Boolean; Depth: Integer);
var Search: TSearchRec; Ext: string; Attributes: DWORD;
begin
  if Stopped or (Depth > 32) then Exit;
  if (Source = '') or (Length(Source) > MaximumSourceLength) or
    Source.Contains(#0) or Source.Contains(#13) or Source.Contains(#10) then Exit;
  if Source.Contains('://') then
  begin FPaths.Add(Source); Exit; end;
  Attributes := GetFileAttributes(PChar(Source));
  if Attributes = INVALID_FILE_ATTRIBUTES then Exit;
  // Junctions and symbolic links cannot recursively send the importer in a loop.
  if Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then
  begin
    if (Attributes and FILE_ATTRIBUTE_REPARSE_POINT <> 0) and not Explicit then Exit;
    if System.SysUtils.FindFirst(IncludeTrailingPathDelimiter(Source) + '*', faAnyFile, Search) = 0 then
    try
      repeat
        if Stopped then Exit;
        if (Search.Name <> '.') and (Search.Name <> '..') then
          Add(IncludeTrailingPathDelimiter(Source) + Search.Name, False, Depth + 1);
      until System.SysUtils.FindNext(Search) <> 0;
    finally System.SysUtils.FindClose(Search); end;
    Exit;
  end;
  Ext := LowerCase(ExtractFileExt(Source));
  if MatchText(Ext, ['.srt', '.ass', '.ssa', '.vtt', '.sub', '.idx']) then
  begin
    if Explicit then FPaths.Add(TPath.GetFullPath(Source));
    Exit;
  end;
  if MatchText(Ext, ['.m3u', '.m3u8', '.pls']) then
  begin
    if Explicit then ReadPlaylist(Source, Depth);
    Exit;
  end;
  if MatchText(Ext, ['.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.ts', '.m2ts', '.vob',
    '.3gp', '.mpg', '.mpeg', '.ogv', '.mp3', '.flac', '.wav', '.aac', '.m4a', '.ogg', '.wma',
    '.opus', '.alac', '.aiff', '.ape']) then FPaths.Add(TPath.GetFullPath(Source));
end;

procedure TMediaImport.ExecuteWithToken(const Token: IIPTVCancelToken);
begin
  FLock.Enter;
  try
    if (FDone <> 0) or FExecuting then Exit;
    if Token <> nil then FTask := Token;
    SettleQueuedCancellation;
    if FDone <> 0 then Exit;
    FExecuting := True;
  finally FLock.Leave; end;
  try
    try
      for var Source in FSources do
      begin
        if Stopped then Break;
        Add(Source, True, 0);
      end;
    except
      FError := 'Some media sources could not be imported. Check access to the files.';
    end;
  finally
    var WasCancelled := CancellationRequested;
    FLock.Enter;
    try
      if WasCancelled or (TInterlocked.CompareExchange(FCancelled, 0, 0) <> 0) or
        ((FTask <> nil) and FTask.Cancelled) then
      begin
        TInterlocked.Exchange(FCancelled, 1);
        FError := 'Media import cancelled.';
      end;
      FExecuting := False; FTask := nil;
      TInterlocked.Exchange(FDone, 1);
    finally FLock.Leave; end;
  end;
end;

procedure TMediaImport.Execute;
begin
  ExecuteWithToken(nil);
end;

function ImportMedia(const Sources: TStrings): IMediaImport;
var Request: IMediaImport; Owner: TMediaImport; Token: IIPTVCancelToken;
begin
  Owner := TMediaImport.Create(Sources);
  Request := Owner; Result := Request;
  if Owner.Finished then Exit;
  try
    Token := ScheduleIPTVTask('media:import:' + TGUID.NewGuid.ToString, tpBackground,
      procedure(const Cancel: IIPTVCancelToken)
      begin
        // Keep the request alive independently of UI ownership. The task
        // token has no reference back to this closure, preventing a refcycle.
        if Request <> nil then Owner.ExecuteWithToken(Cancel);
      end);
    if Token = nil then Owner.RejectQueue else Owner.AttachTask(Token);
  except Owner.RejectQueue; end;
end;

end.
