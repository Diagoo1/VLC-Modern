unit MP4KeyFrames;

// Resume support: a position near PositionMS that LibVLC 3 can show at once.
// Its MP4 demuxer starts at the last sync sample not after the FIRST sample of
// the chunk that holds the requested time, and decodes everything up to that
// time before it shows a picture (up to ~10 s of film, 0.5-0.9 s of blank
// window). A chunk that begins on (or just after) a sync sample needs none.
// Any unusual index returns False and the caller keeps the exact position.

interface

function MP4QuickStart(const Path: string; PositionMS, MaxRewindMS: Int64; out StartMS: Int64): Boolean;

implementation

uses System.SysUtils, System.Classes, System.Math;

const
  MaxTable = 32 * 1024 * 1024;

type
  TBox = record Start, Body, Finish: Int64; Kind: Cardinal; end;

function Tag(const S: AnsiString): Cardinal;
begin
  Result := (Ord(S[1]) shl 24) or (Ord(S[2]) shl 16) or (Ord(S[3]) shl 8) or Ord(S[4]);
end;

function BE32(const Data: TBytes; At: Integer): Cardinal;
begin
  if (At < 0) or (At + 4 > Length(Data)) then raise EReadError.Create('MP4 table is short');
  Result := (Cardinal(Data[At]) shl 24) or (Cardinal(Data[At + 1]) shl 16) or
    (Cardinal(Data[At + 2]) shl 8) or Data[At + 3];
end;

function ReadBytes(Stream: TStream; At, Count: Int64): TBytes;
begin
  if (Count < 0) or (Count > MaxTable) then raise EReadError.Create('MP4 table size');
  SetLength(Result, Integer(Count));
  Stream.Position := At;
  if Count > 0 then Stream.ReadBuffer(Result[0], Integer(Count));
end;

function NextBox(Stream: TStream; At, Limit: Int64; out Box: TBox): Boolean;
begin
  Result := False;
  if At + 8 > Limit then Exit;
  var Head := ReadBytes(Stream, At, Min(Int64(16), Limit - At));
  var Size := Int64(BE32(Head, 0));
  Box.Kind := BE32(Head, 4); Box.Start := At; Box.Body := At + 8;
  if Size = 1 then
  begin
    Size := (Int64(BE32(Head, 8)) shl 32) or BE32(Head, 12);
    Box.Body := At + 16;
  end
  else if Size = 0 then Size := Limit - At;
  Box.Finish := At + Size;
  Result := (Size >= Box.Body - At) and (Box.Finish <= Limit) and (Box.Finish > At);
end;

function FindBox(Stream: TStream; At, Limit: Int64; Kind: Cardinal; out Box: TBox): Boolean;
begin
  for var Guard := 1 to 4096 do
  begin
    if not NextBox(Stream, At, Limit, Box) then Exit(False);
    if Box.Kind = Kind then Exit(True);
    At := Box.Finish;
  end;
  Result := False;
end;

// Offset of the media timeline inside the movie timeline. Only the plain
// single-edit form (used for B-frame delay) is understood.
function EditShift(Stream: TStream; const Track: TBox; out Shift: Int64): Boolean;
var Edits, List: TBox;
begin
  Shift := 0;
  if not FindBox(Stream, Track.Body, Track.Finish, Tag('edts'), Edits) or
    not FindBox(Stream, Edits.Body, Edits.Finish, Tag('elst'), List) then Exit(True);
  var Data := ReadBytes(Stream, List.Body, List.Finish - List.Body);
  if BE32(Data, 4) <> 1 then Exit(False);
  if Data[0] = 1 then Shift := (Int64(BE32(Data, 16)) shl 32) or BE32(Data, 20)
  else Shift := Integer(BE32(Data, 12));
  Result := Shift >= 0;
end;

type
  TTable = record Count: Integer; Data: TBytes; end;

function ReadTable(Stream: TStream; const Table: TBox; Kind: Cardinal; EntrySize: Integer; out Value: TTable): Boolean;
var Box: TBox;
begin
  if not FindBox(Stream, Table.Body, Table.Finish, Kind, Box) then Exit(False);
  Value.Data := ReadBytes(Stream, Box.Body, Box.Finish - Box.Body);
  var Count := Int64(BE32(Value.Data, 4));
  Result := (Count > 0) and (8 + Count * EntrySize <= Length(Value.Data));
  Value.Count := Integer(Count);
end;

function TrackQuickStart(Stream: TStream; const Track: TBox; PositionMS, MaxRewindMS: Int64; out StartMS: Int64): Boolean;
var Media, Box, Info, Table: TBox; Shift: Int64; Keys, Times, Chunks: TTable;
    Run, KeyAt: Integer; Sample, Clock, KeySample: Int64;

  // Forward only: decode time of a sample number.
  function TimeOf(Number: Int64): Int64;
  begin
    while (Run < Times.Count - 1) and (Number >= Sample + BE32(Times.Data, 8 + Run * 8)) do
    begin
      Inc(Clock, Int64(BE32(Times.Data, 8 + Run * 8)) * BE32(Times.Data, 12 + Run * 8));
      Inc(Sample, BE32(Times.Data, 8 + Run * 8));
      Inc(Run);
    end;
    Result := Clock + (Number - Sample) * BE32(Times.Data, 12 + Run * 8);
  end;

begin
  Result := False;
  if not FindBox(Stream, Track.Body, Track.Finish, Tag('mdia'), Media) or
    not FindBox(Stream, Media.Body, Media.Finish, Tag('hdlr'), Box) then Exit;
  var Data := ReadBytes(Stream, Box.Body, Min(Int64(12), Box.Finish - Box.Body));
  if BE32(Data, 8) <> Tag('vide') then Exit;
  if not EditShift(Stream, Track, Shift) or
    not FindBox(Stream, Media.Body, Media.Finish, Tag('mdhd'), Box) then Exit;
  Data := ReadBytes(Stream, Box.Body, Min(Int64(24), Box.Finish - Box.Body));
  var Scale := Int64(BE32(Data, IfThen(Data[0] = 1, 20, 12)));
  if (Scale <= 0) or
    not FindBox(Stream, Media.Body, Media.Finish, Tag('minf'), Info) or
    not FindBox(Stream, Info.Body, Info.Finish, Tag('stbl'), Table) or
    not ReadTable(Stream, Table, Tag('stss'), 4, Keys) or
    not ReadTable(Stream, Table, Tag('stts'), 8, Times) or
    not ReadTable(Stream, Table, Tag('stsc'), 12, Chunks) then Exit;
  // Only the entry count of the chunk offsets is needed.
  if not FindBox(Stream, Table.Body, Table.Finish, Tag('stco'), Box) and
    not FindBox(Stream, Table.Body, Table.Finish, Tag('co64'), Box) then Exit;
  Data := ReadBytes(Stream, Box.Body, Min(Int64(8), Box.Finish - Box.Body));
  var ChunkCount := Int64(BE32(Data, 4));

  var Target := PositionMS * Scale div 1000 + Shift;
  var Cheap := Scale * 2 div 5; // 0.4 s of film decodes in a few frames' time
  Run := 0; Sample := 1; Clock := 0; KeyAt := 0; KeySample := 0;
  var KeyTime := Int64(0); var Best := Int64(-1); var First := Int64(1);
  for var Group := 0 to Chunks.Count - 1 do
  begin
    var Chunk := Int64(BE32(Chunks.Data, 8 + Group * 12));
    var PerChunk := Int64(BE32(Chunks.Data, 12 + Group * 12));
    var Next := ChunkCount + 1;
    if Group < Chunks.Count - 1 then Next := BE32(Chunks.Data, 20 + Group * 12);
    if PerChunk <= 0 then Exit;
    while Chunk < Next do
    begin
      while (KeyAt < Keys.Count) and (BE32(Keys.Data, 8 + KeyAt * 4) <= First) do
      begin
        KeySample := BE32(Keys.Data, 8 + KeyAt * 4); Inc(KeyAt);
        KeyTime := TimeOf(KeySample);
      end;
      var Time := TimeOf(First);
      if Time > Target then
      begin
        Break;
      end;
      if (KeySample > 0) and (Time - KeyTime <= Cheap) and (Time >= Shift) then Best := Time;
      Inc(First, PerChunk); Inc(Chunk);
    end;
    if Chunk < Next then Break;
  end;
  Result := Best >= 0;
  if not Result then Exit;
  // Rounded up: one millisecond early would select the previous chunk.
  StartMS := ((Best - Shift) * 1000 + Scale - 1) div Scale + 1;
  Result := (StartMS <= PositionMS) and (PositionMS - StartMS <= MaxRewindMS);
end;

function MP4QuickStart(const Path: string; PositionMS, MaxRewindMS: Int64; out StartMS: Int64): Boolean;
var Movie, Track: TBox;
begin
  Result := False; StartMS := 0;
  try
    var Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      if not FindBox(Stream, 0, Stream.Size, Tag('moov'), Movie) then Exit;
      var At := Movie.Body;
      for var Guard := 1 to 64 do
      begin
        if not FindBox(Stream, At, Movie.Finish, Tag('trak'), Track) then Exit;
        if TrackQuickStart(Stream, Track, PositionMS, MaxRewindMS, StartMS) then Exit(True);
        At := Track.Finish;
      end;
    finally Stream.Free; end;
  except
    Result := False; // an unreadable index only loses the shortcut
  end;
end;

end.
