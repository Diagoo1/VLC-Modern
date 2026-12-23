unit MKVKeyFrames;

// Resume support for Matroska/WebM, the counterpart of MP4KeyFrames: the last
// indexed video picture at or before a position. LibVLC 3 starts decoding
// there and shows nothing before the requested time, so starting on the
// indexed picture itself puts it on screen at once.
// Any unusual or missing index returns False (the exact position is kept).

interface

function MKVQuickStart(const Path: string; PositionMS, MaxRewindMS: Int64; out StartMS: Int64): Boolean;

implementation

uses System.SysUtils, System.Classes, System.Math;

const
  MaxIndex = 16 * 1024 * 1024;
  idEBML = $1A45DFA3; idSegment = $18538067; idSeekHead = $114D9B74; idSeek = $4DBB;
  idSeekID = $53AB; idSeekPosition = $53AC; idInfo = $1549A966; idTimeScale = $2AD7B1;
  idTracks = $1654AE6B; idTrackEntry = $AE; idTrackNumber = $D7; idTrackType = $83;
  idCues = $1C53BB6B; idCuePoint = $BB; idCueTime = $B3; idCueTracks = $B7; idCueTrack = $F7;
  idCluster = $1F43B675;

type
  // A cursor over the children of one element held in memory.
  TNode = record
    Data: TBytes; At, Finish: Integer;
    Kind: Cardinal; Body, Size: Integer;
    function Next: Boolean;
    function Child: TNode;
    function Value: UInt64;
  end;

function VInt(const Data: TBytes; var At: Integer; Finish: Integer; KeepMark: Boolean; out Value: UInt64): Boolean;
begin
  Result := False; Value := 0;
  if At >= Finish then Exit;
  var First := Data[At]; var Count := 1; var Mark := $80;
  while (Mark > 0) and (First and Mark = 0) do begin Mark := Mark shr 1; Inc(Count); end;
  if (Mark = 0) or (At + Count > Finish) then Exit;
  if KeepMark then Value := First else Value := First and (Mark - 1);
  for var I := 1 to Count - 1 do Value := (Value shl 8) or Data[At + I];
  Inc(At, Count);
  Result := True;
end;

function TNode.Next: Boolean;
var ID, Length: UInt64;
begin
  Result := VInt(Data, At, Finish, True, ID) and VInt(Data, At, Finish, False, Length) and
    (ID <= High(Cardinal)) and (Length <= UInt64(Finish - At));
  if not Result then Exit;
  Kind := Cardinal(ID); Body := At; Size := Integer(Length);
  Inc(At, Size);
end;

function TNode.Child: TNode;
begin
  Result := Default(TNode);
  Result.Data := Data; Result.At := Body; Result.Finish := Body + Size;
end;

function TNode.Value: UInt64;
begin
  Result := 0;
  for var I := 0 to Min(Size, 8) - 1 do Result := (Result shl 8) or Data[Body + I];
end;

// Header of the element at Position; Body is its content offset in the file.
function Header(Stream: TStream; Position: Int64; out Kind: Cardinal; out Body: Int64; out Size: UInt64): Boolean;
var Data: TBytes; ID: UInt64; At: Integer;
begin
  Result := False;
  if (Position < 0) or (Position >= Stream.Size) then Exit;
  SetLength(Data, Integer(Min(Int64(16), Stream.Size - Position)));
  Stream.Position := Position; Stream.ReadBuffer(Data[0], Length(Data));
  At := 0;
  if not VInt(Data, At, Length(Data), True, ID) or not VInt(Data, At, Length(Data), False, Size) or
    (ID > High(Cardinal)) then Exit;
  Kind := Cardinal(ID); Body := Position + At;
  Result := True;
end;

function Load(Stream: TStream; Position: Int64; Expected: Cardinal; out Node: TNode): Boolean;
var Kind: Cardinal; Body: Int64; Size: UInt64;
begin
  Node := Default(TNode);
  Result := Header(Stream, Position, Kind, Body, Size) and (Kind = Expected) and (Size <= MaxIndex) and
    (Body + Int64(Size) <= Stream.Size) and (Size > 0);
  if not Result then Exit;
  SetLength(Node.Data, Integer(Size)); Node.Finish := Integer(Size);
  Stream.Position := Body; Stream.ReadBuffer(Node.Data[0], Integer(Size));
end;

function MKVQuickStart(const Path: string; PositionMS, MaxRewindMS: Int64; out StartMS: Int64): Boolean;
var Kind: Cardinal; Body: Int64; Size: UInt64; Node, Item, Part: TNode;
begin
  Result := False; StartMS := 0;
  try
    var Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      if not Header(Stream, 0, Kind, Body, Size) or (Kind <> idEBML) or (Size > MaxIndex) or
        not Header(Stream, Body + Int64(Size), Kind, Body, Size) or (Kind <> idSegment) then Exit;
      var Segment := Body; var InfoAt := Int64(-1); var TracksAt := Int64(-1); var CuesAt := Int64(-1);
      // The elements before the first cluster, plus what the seek head points to.
      var At := Segment;
      for var Guard := 1 to 64 do
      begin
        if not Header(Stream, At, Kind, Body, Size) or (Kind = idCluster) or
          (Size > UInt64(Stream.Size - Body)) then Break;
        case Kind of
          idInfo: InfoAt := At;
          idTracks: TracksAt := At;
          idCues: CuesAt := At;
          idSeekHead:
            if Load(Stream, At, idSeekHead, Node) then
              while Node.Next do
                if Node.Kind = idSeek then
                begin
                  Item := Node.Child; var Target := UInt64(0); var Offset := Int64(-1);
                  while Item.Next do
                    if Item.Kind = idSeekID then Target := Item.Value
                    else if Item.Kind = idSeekPosition then Offset := Int64(Item.Value);
                  if Offset >= 0 then
                    case Target of
                      idInfo: if InfoAt < 0 then InfoAt := Segment + Offset;
                      idTracks: if TracksAt < 0 then TracksAt := Segment + Offset;
                      idCues: if CuesAt < 0 then CuesAt := Segment + Offset;
                    end;
                end;
        end;
        At := Body + Int64(Size);
      end;
      if (TracksAt < 0) or (CuesAt < 0) then Exit;

      var Scale := UInt64(1000000); // nanoseconds per index unit
      if (InfoAt >= 0) and Load(Stream, InfoAt, idInfo, Node) then
        while Node.Next do if Node.Kind = idTimeScale then Scale := Node.Value;
      if (Scale = 0) or (Scale > 1000000000) then Exit;

      var VideoTrack := UInt64(0);
      if not Load(Stream, TracksAt, idTracks, Node) then Exit;
      while (VideoTrack = 0) and Node.Next do
        if Node.Kind = idTrackEntry then
        begin
          Item := Node.Child; var Number := UInt64(0); var TrackType := UInt64(0);
          while Item.Next do
            if Item.Kind = idTrackNumber then Number := Item.Value
            else if Item.Kind = idTrackType then TrackType := Item.Value;
          if TrackType = 1 then VideoTrack := Number;
        end;
      if VideoTrack = 0 then Exit;

      var Best := Int64(-1);
      if not Load(Stream, CuesAt, idCues, Node) then Exit;
      while Node.Next do
        if Node.Kind = idCuePoint then
        begin
          Item := Node.Child; var Time := UInt64(0); var Video := False;
          while Item.Next do
            if Item.Kind = idCueTime then Time := Item.Value
            else if Item.Kind = idCueTracks then
            begin
              Part := Item.Child;
              while Part.Next do
                if (Part.Kind = idCueTrack) and (Part.Value = VideoTrack) then Video := True;
            end;
          if not Video or (Time > UInt64(High(Int64)) div Scale) then Continue;
          // Rounded up: starting before the picture would select the previous one.
          var TimeMS := Int64((Time * Scale + 999999) div 1000000) + 1;
          if (TimeMS <= PositionMS) and (TimeMS > Best) then Best := TimeMS;
        end;
      StartMS := Best;
      Result := (Best >= 0) and (PositionMS - Best <= MaxRewindMS);
    finally Stream.Free; end;
  except
    Result := False; // an unreadable index only loses the shortcut
  end;
end;

end.
