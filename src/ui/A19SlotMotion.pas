unit A19SlotMotion;

{ A19: bounded, collision-checked vacancy lane motion for owner-drawn IPTV.
  All paths are precomputed/tested OFFLINE, so there is no A* on UI thread.
  Unsupported cases retain their existing layout instead of unsafe FLIP. }

interface

uses
  System.SysUtils, System.Classes, System.Types, System.Math,
  System.IOUtils, Winapi.Windows, A19ReflowRoutes;

const
  A19_MAX_CARDS = 18;
  A19_MAX_MOVES = 128;
  A19_ALPHABET = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_';

type
  TA19RectArray = array[0..A19_MAX_CARDS-1] of TRect;
  TA19Move = record
    Tile, Src, Dest, Wave: Integer;
  end;
  // Test-only numeric samples. Formatting and disk I/O occur after Stop.
  TA22DrawSample = record
    Frame, Index, DPI, Columns, SidebarWidth: Integer;
    MediaID: string;
    Card, View: TRect;
    RenderMs, GeometryMs, SidebarMs, CatalogMs, CopyMs: Double;
  end;
  TA19SlotMotion = class
  private
    FActive: Boolean;
    FCompact, FUniformTiming: Boolean;
    FWaveEnds: array[0..A19_MAX_MOVES-1] of Double;
    FTotalDistance: Double;
    FOldColumns, FNewColumns, FItemCount, FFirstItem: Integer;
    FCellColumns, FWaveCount, FMoveCount: Integer;
    FMoves: array[0..A19_MAX_MOVES-1] of TA19Move;
    FStartRects, FRects: TA19RectArray;
    FIdentities: array[0..A19_MAX_CARDS-1] of string;
    FHasSafeRects: Boolean;
    FFrameNumber, FLogRows: Integer;
    FLogPath: string;
    FLog: TArray<TA22DrawSample>;
    FFrameStartRow: Integer;
    FLogOverflow: Boolean;
    function DecodeCell(const Ch: Char): Integer;
    function MakeCanonical(Cell: Integer; const View: TRect;
      DPI, Section: Integer; RTL: Boolean): TRect;
    function Interpolate(const A, B: TRect; T: Double): TRect;
    function Collides(const Boxes: TA19RectArray; Count: Integer): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    function Prepare(const Starts: TA19RectArray;
      const Identities: array of string;
      OldColumns, NewColumns, FirstItem, Count: Integer): Boolean;
    function Matches(const Identities: array of string;
      FirstItem, Count: Integer): Boolean;
    function Update(Progress: Double; const View: TRect;
      DPI, Section: Integer; RTL: Boolean;
      const OldFinals, Finals: TA19RectArray): Boolean;
    function CurrentRect(RelativeIndex: Integer): TRect;
    procedure BeginFrame;
    procedure EndFrame(RenderMs, GeometryMs, SidebarMs, CatalogMs, CopyMs: Double);
    procedure RecordDraw(AbsoluteIndex: Integer; const MediaID: string;
      const Card, View: TRect; DPI, Columns, SidebarWidth: Integer;
      LastRenderMs: Double);
    procedure FlushLog;
    procedure Cancel;
    property Active: Boolean read FActive;
    property OldColumns: Integer read FOldColumns;
    property NewColumns: Integer read FNewColumns;
    property ItemCount: Integer read FItemCount;
    property WaveCount: Integer read FWaveCount;
    property FirstItem: Integer read FFirstItem;
    property HasSafeRects: Boolean read FHasSafeRects;
    property Compact: Boolean read FCompact;
    property UniformTiming: Boolean read FUniformTiming;
    property TotalDistance: Double read FTotalDistance;
    function Logging: Boolean;
  end;

implementation

constructor TA19SlotMotion.Create;
begin
  inherited Create;
  FUniformTiming := GetEnvironmentVariable('VLC_IPTV_A21_COMPACT_REFLOW') = '1';
  FLogPath := Trim(GetEnvironmentVariable('VLC_IPTV_A19_FRAME_LOG'));
  if FLogPath <> '' then SetLength(FLog, 32000);
end;

destructor TA19SlotMotion.Destroy;
begin
  FlushLog;
  SetLength(FLog, 0);
  inherited Destroy;
end;

procedure TA19SlotMotion.Cancel;
begin
  FActive := False;
  FHasSafeRects := False;
end;

function TA19SlotMotion.DecodeCell(const Ch: Char): Integer;
begin
  Result := Pos(Ch, A19_ALPHABET) - 1;
end;

function TA19SlotMotion.Prepare(const Starts: TA19RectArray;
  const Identities: array of string;
  OldColumns, NewColumns, FirstItem, Count: Integer): Boolean;
var
  Plan: string;
  Board: array[0..127] of Integer;
  I, J, K, Src, Dest, Token, Wave, WaveStart: Integer;
  WaveDistance, Distance: Double;
  // Decode a compact wave as a transaction against the same start board.
  // A target may be occupied only if that tile also leaves in this wave.
  function CommitWave: Boolean;
  var A, B: Integer;
  begin
    Result := False;
    if WaveStart = FMoveCount then Exit;
    if Wave >= Length(FWaveEnds) then Exit;
    WaveDistance := 0;
    for A := WaveStart to FMoveCount-1 do
    begin
      for B := WaveStart to A-1 do
        if (FMoves[A].Src=FMoves[B].Src) or
           (FMoves[A].Dest=FMoves[B].Dest) then Exit;
      Distance := Sqrt(Sqr(FMoves[A].Src mod FCellColumns -
        FMoves[A].Dest mod FCellColumns) + Sqr(FMoves[A].Src div FCellColumns -
        FMoves[A].Dest div FCellColumns));
      WaveDistance := Max(WaveDistance,Distance);
    end;
    for A := WaveStart to FMoveCount-1 do Board[FMoves[A].Src] := -1;
    for A := WaveStart to FMoveCount-1 do
    begin
      if Board[FMoves[A].Dest] <> -1 then Exit;
      Board[FMoves[A].Dest] := FMoves[A].Tile;
    end;
    FTotalDistance := FTotalDistance + WaveDistance;
    FWaveEnds[Wave] := FTotalDistance;
    Result := WaveDistance > 0;
  end;
begin
  Result := False;
  Cancel;
  if (OldColumns < 2) or (NewColumns < 2) or
     (Abs(OldColumns-NewColumns) <> 1) or
     (Count < 2) or (Count > A19_MAX_CARDS) or
     (Length(Identities) < Count) then Exit;
  // Use a new path only when its swept geometry AND visibility ceiling
  // were independently proved. Otherwise keep A20's known route. The
  // optional time normalization does not change that route's geometry.
  Plan := '';
  if FUniformTiming then Plan := A21RouteFor(OldColumns, NewColumns, Count);
  FCompact := Plan <> '';
  if not FCompact then Plan := A19RouteFor(OldColumns, NewColumns, Count);
  if Plan = '' then Exit;
  FOldColumns := OldColumns;
  FNewColumns := NewColumns;
  FFirstItem := FirstItem;
  FItemCount := Count;
  FCellColumns := Max(OldColumns, NewColumns);
  FMoveCount := 0;
  FWaveCount := 1;
  FStartRects := Starts;
  for I := 0 to Count - 1 do
    FIdentities[I] := Identities[I];
  for I := 0 to High(Board) do Board[I] := -1;
  for I := 0 to Count - 1 do
    Board[(I div OldColumns)*FCellColumns+(I mod OldColumns)] := I;
  Wave := 0;
  WaveStart := 0;
  FTotalDistance := 0;
  J := 1;
  while J <= Length(Plan) do
  begin
    if Plan[J] = '|' then
    begin
      if FCompact and not CommitWave then Exit;
      WaveStart := FMoveCount;
      Inc(Wave);
      Inc(J);
      Continue;
    end;
    if (J = Length(Plan)) or (FMoveCount >= A19_MAX_MOVES) then Exit;
    Src := DecodeCell(Plan[J]);
    Dest := DecodeCell(Plan[J+1]);
    if (Src < 0) or (Dest < 0) or
       (Src >= Length(Board)) or (Dest >= Length(Board)) then Exit;
    Token := Board[Src];
    if (Token < 0) or ((not FCompact) and (Board[Dest] <> -1)) then Exit;
    FMoves[FMoveCount].Tile := Token;
    FMoves[FMoveCount].Src := Src;
    FMoves[FMoveCount].Dest := Dest;
    FMoves[FMoveCount].Wave := Wave;
    Inc(FMoveCount);
    if not FCompact then
    begin
      Board[Dest] := Token;
      Board[Src] := -1;
    end;
    Inc(J,2);
  end;
  if FCompact and not CommitWave then Exit;
  FWaveCount := Wave+1;
  if FUniformTiming then
  begin
    // Use physical path length in cell units for old and compact routes.
    // Both remain sequences of non-overlapping swept rectangles.
    FTotalDistance := 0;
    for Wave := 0 to FWaveCount-1 do
    begin
      WaveDistance := 0;
      for K := 0 to FMoveCount-1 do
        if FMoves[K].Wave = Wave then
        begin
          Distance := Sqrt(Sqr(FMoves[K].Src mod FCellColumns - FMoves[K].Dest mod FCellColumns) +
            Sqr(FMoves[K].Src div FCellColumns - FMoves[K].Dest div FCellColumns));
          WaveDistance := Max(WaveDistance,Distance);
        end;
      if WaveDistance <= 0 then Exit;
      FTotalDistance := FTotalDistance+WaveDistance;
      FWaveEnds[Wave] := FTotalDistance;
    end;
  end;
  // The route must reach the exact target row-major ordering, never a
  // different item at the last frame. This check also catches corrupt data.
  for I := 0 to Count-1 do
    if Board[(I div NewColumns)*FCellColumns + I mod NewColumns] <> I then Exit;
  FActive := True;
  Result := True;
end;

function TA19SlotMotion.Matches(const Identities: array of string;
  FirstItem, Count: Integer): Boolean;
var I: Integer;
begin
  Result := FActive and (FFirstItem = FirstItem) and
    (FItemCount = Count) and (Length(Identities) >= Count);
  if not Result then Exit;
  for I := 0 to Count - 1 do
    if Identities[I] <> FIdentities[I] then Exit(False);
end;

function TA19SlotMotion.Interpolate(const A, B: TRect; T: Double): TRect;
begin
  T := EnsureRange(T,0.0,1.0);
  Result := Rect(Round(A.Left+(B.Left-A.Left)*T),
    Round(A.Top+(B.Top-A.Top)*T),
    Round(A.Right+(B.Right-A.Right)*T),
    Round(A.Bottom+(B.Bottom-A.Bottom)*T));
end;

function TA19SlotMotion.MakeCanonical(Cell: Integer;
  const View: TRect; DPI, Section: Integer; RTL: Boolean): TRect;
var
  Gap, CardW, CardH, GroupW, X, Y, Col, Row: Integer;
  function Px(N: Integer): Integer;
  begin Result := MulDiv(N,DPI,96); end;
begin
  Gap := Px(14);
  CardW := Min(Px(206),Max(1,(View.Width - (FCellColumns-1)*Gap) div FCellColumns));
  if Section in [2,3] then
    CardH := Min(Px(53)+(CardW*3) div 2,Max(Px(100),View.Height-Px(9)))
  else CardH := Px(126);
  GroupW := FCellColumns*CardW+(FCellColumns-1)*Gap;
  Row := Cell div FCellColumns;
  Col := Cell mod FCellColumns;
  if RTL then Col := FCellColumns-1-Col;
  X := View.Left+Max(0,(View.Width-GroupW) div 2)+Col*(CardW+Gap);
  Y := View.Top+Row*(CardH+Gap);
  Result := Rect(X,Y,X+CardW,Y+CardH);
end;

function TA19SlotMotion.Collides(const Boxes: TA19RectArray; Count: Integer): Boolean;
var
  I, J: Integer;
begin
  Result := False;
  for I := 0 to Count-1 do
    for J := I+1 to Count-1 do
      if (Min(Boxes[I].Right,Boxes[J].Right)-Max(Boxes[I].Left,Boxes[J].Left) >= 2) and
         (Min(Boxes[I].Bottom,Boxes[J].Bottom)-Max(Boxes[I].Top,Boxes[J].Top) >= 2) then
        Exit(True);
end;

function TA19SlotMotion.Update(Progress: Double; const View: TRect;
  DPI, Section: Integer; RTL: Boolean;
  const OldFinals, Finals: TA19RectArray): Boolean;
var
  Cells: array[0..A19_MAX_CARDS-1] of Integer;
  MoveSrc, MoveDest: array[0..A19_MAX_CARDS-1] of Integer;
  Proposed: TA19RectArray;
  Wave, I, K, Cell, Gap, MinW: Integer;
  MixT, Inner, Phase, PathPosition, WaveStartDistance: Double;
  A, B: TRect;
begin
  Result := False;
  if not FActive then Exit;
  // The route is only STARTED when the minimum width fits; during a real
  // WM_SIZE reversal its geometry must still follow the shrinking viewport.
  // Rejecting a transient narrower frame froze the image and created an
  // end-of-animation teleport, so do not bail out during an active route.
  Gap := MulDiv(14,DPI,96);
  MinW := MulDiv(160,DPI,96);
  Progress := EnsureRange(Progress,0.0,1.0);
  for I := 0 to FItemCount-1 do
  begin
    Cells[I] := (I div FOldColumns)*FCellColumns + (I mod FOldColumns);
    MoveSrc[I] := -1;
    MoveDest[I] := -1;
  end;
  // Identical topology and identity before and after each reserved move.
  if Progress <= 0.12 then
  begin
    Phase := Progress / 0.12;
    MixT := Phase*Phase*(3.0-2.0*Phase);
    for I := 0 to FItemCount-1 do
    begin
      // Reversing a sidebar gesture must land at the OLD layout evaluated
      // for the CURRENT viewport width, not the stale width at route start.
      A := OldFinals[I];
      Proposed[I] := Interpolate(A,MakeCanonical(Cells[I],View,DPI,Section,RTL),MixT);
    end;
  end
  else
  begin
    Inner := EnsureRange((Progress-0.12)/0.76,0.0,1.0);
    if FUniformTiming then
    begin
      // Allocate time in proportion to the longest movement in each wave.
      // One shared phase preserves the verified swept-rectangle separation.
      PathPosition := Inner*FTotalDistance;
      Wave := 0;
      while (Wave < FWaveCount) and (PathPosition >= FWaveEnds[Wave]) do Inc(Wave);
      Phase := 0;
      if Wave < FWaveCount then
      begin
        WaveStartDistance := 0;
        if Wave > 0 then WaveStartDistance := FWaveEnds[Wave-1];
        Phase := EnsureRange((PathPosition-WaveStartDistance)/
          Max(0.00001,FWaveEnds[Wave]-WaveStartDistance),0.0,1.0);
      end;
      // Avoid full stops at every intermediate vacancy. The remaining
      // smoothstep component eases the turn without accelerating 3x anew.
      MixT := 0.65*Phase + 0.35*Phase*Phase*(3.0-2.0*Phase);
    end
    else
    begin
      Wave := Min(FWaveCount,Trunc(Inner*FWaveCount));
      Phase := Inner*FWaveCount-Wave;
      MixT := Phase*Phase*(3.0-2.0*Phase);
    end;
    for K := 0 to FMoveCount-1 do
    begin
      I := FMoves[K].Tile;
      if FMoves[K].Wave < Wave then Cells[I] := FMoves[K].Dest
      else if FMoves[K].Wave = Wave then
      begin
        MoveSrc[I] := FMoves[K].Src;
        MoveDest[I] := FMoves[K].Dest;
      end;
    end;
    for I := 0 to FItemCount-1 do
    begin
      Cell := Cells[I];
      if MoveSrc[I] >= 0 then
      begin
        A := MakeCanonical(MoveSrc[I],View,DPI,Section,RTL);
        B := MakeCanonical(MoveDest[I],View,DPI,Section,RTL);
        Proposed[I] := Interpolate(A,B,MixT);
      end
      else Proposed[I] := MakeCanonical(Cell,View,DPI,Section,RTL);
      if Progress > 0.88 then
      begin
        Phase := (Progress-0.88)/0.12;
        MixT := Phase*Phase*(3.0-2.0*Phase);
        Proposed[I] := Interpolate(Proposed[I],Finals[I],MixT);
      end;
    end;
  end;
  if Collides(Proposed,FItemCount) then Exit;
  FRects := Proposed;
  FHasSafeRects := True;
  Result := True;
end;

function TA19SlotMotion.CurrentRect(RelativeIndex: Integer): TRect;
begin
  Result := TRect.Empty;
  if (RelativeIndex >= 0) and (RelativeIndex < FItemCount) then
    Result := FRects[RelativeIndex];
end;

procedure TA19SlotMotion.BeginFrame;
begin
  Inc(FFrameNumber);
  FFrameStartRow := FLogRows;
end;

function TA19SlotMotion.Logging: Boolean;
begin
  Result := Length(FLog) > 0;
end;

procedure TA19SlotMotion.RecordDraw(AbsoluteIndex: Integer;
  const MediaID: string; const Card, View: TRect;
  DPI, Columns, SidebarWidth: Integer; LastRenderMs: Double);
begin
  // Keep the old signature for source compatibility; LastRenderMs used to
  // belong to the PREVIOUS render. EndFrame assigns the correct sample.
  if not Logging then Exit;
  if FLogRows >= Length(FLog) then
  begin
    FLogOverflow := True;
    Exit;
  end;
  FLog[FLogRows].Frame := FFrameNumber;
  FLog[FLogRows].Index := AbsoluteIndex;
  FLog[FLogRows].MediaID := MediaID;
  FLog[FLogRows].Card := Card;
  FLog[FLogRows].View := View;
  FLog[FLogRows].DPI := DPI;
  FLog[FLogRows].Columns := Columns;
  FLog[FLogRows].SidebarWidth := SidebarWidth;
  Inc(FLogRows);
end;

procedure TA19SlotMotion.EndFrame(RenderMs, GeometryMs, SidebarMs, CatalogMs, CopyMs: Double);
var I: Integer;
begin
  if not Logging then Exit;
  for I := FFrameStartRow to FLogRows-1 do
  begin
    FLog[I].RenderMs := RenderMs;
    FLog[I].GeometryMs := GeometryMs;
    FLog[I].SidebarMs := SidebarMs;
    FLog[I].CatalogMs := CatalogMs;
    FLog[I].CopyMs := CopyMs;
  end;
end;

procedure TA19SlotMotion.FlushLog;
var Header, Folder, Mid: string; I: Integer; B: TStringBuilder;
    R: TA22DrawSample; Fmt: TFormatSettings;
begin
  if (not Logging) or (FLogRows=0) then Exit;
  Header := 'frame_id,media_id,left,top,right,bottom,viewport_left,viewport_top,'+
    'viewport_right,viewport_bottom,dpi,columns,sidebar_width,index,render_ms,'+
    'geometry_ms,sidebar_ms,catalog_ms,copy_ms'+sLineBreak;
  Fmt := TFormatSettings.Invariant;
  B := TStringBuilder.Create;
  try
    try
      Folder := ExtractFilePath(FLogPath);
      if (Folder<>'') and not TDirectory.Exists(Folder) then TDirectory.CreateDirectory(Folder);
      for I:=0 to FLogRows-1 do
      begin
        R:=FLog[I];
        Mid:=StringReplace(R.MediaID,',','_', [rfReplaceAll]);
        Mid:=StringReplace(Mid,#13,'_', [rfReplaceAll]);
        Mid:=StringReplace(Mid,#10,'_', [rfReplaceAll]);
        B.AppendLine(Format('%d-%d,%s,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%.3f,%.3f,%.3f,%.3f,%.3f',
          [GetCurrentProcessId,R.Frame,Mid,R.Card.Left,R.Card.Top,R.Card.Right,R.Card.Bottom,
           R.View.Left,R.View.Top,R.View.Right,R.View.Bottom,R.DPI,R.Columns,R.SidebarWidth,
           R.Index,R.RenderMs,R.GeometryMs,R.SidebarMs,R.CatalogMs,R.CopyMs],Fmt));
      end;
      if TFile.Exists(FLogPath) then TFile.AppendAllText(FLogPath,B.ToString,TEncoding.UTF8)
      else TFile.WriteAllText(FLogPath,Header+B.ToString,TEncoding.UTF8);
      if FLogOverflow then TFile.WriteAllText(FLogPath+'.overflow','INCOMPLETE: sample buffer exhausted',TEncoding.UTF8);
      for I:=0 to FLogRows-1 do FLog[I].MediaID:='';
      FLogRows:=0;
      FFrameStartRow:=0;
    except
      on E: Exception do OutputDebugString(PChar('A22 telemetry write failure: '+E.ClassName));
    end;
  finally B.Free;end;
end;

end.
