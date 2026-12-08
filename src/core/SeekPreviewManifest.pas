unit SeekPreviewManifest;

interface

uses System.SysUtils, SeekPreviewModel;

function ValidSeekPreviewURL(const Value: string): Boolean;
function ResolveSeekPreviewURL(const BaseURL, Reference: string; out URL: string): Boolean;
function FindSeekPreviewCue(const Track: TSeekPreviewTrack; TargetMS: Int64;
  out Cue: TSeekPreviewCue): Boolean;
function ParseSeekPreviewWebVTT(const Text, BaseURL: string;
  out Track: TSeekPreviewTrack; out ErrorText: string): Boolean;
function ParseSeekPreviewHLS(const Text, BaseURL: string;
  out Tracks: TArray<TSeekPreviewTrack>; out ErrorText: string): Boolean;
function ParseSeekPreviewDASH(const Text, BaseURL: string;
  out Tracks: TArray<TSeekPreviewTrack>; out ErrorText: string): Boolean;

implementation

uses System.Classes, System.Math, System.StrUtils, System.IOUtils,
  System.Net.URLClient, System.Generics.Collections, System.Variants,
  Xml.XMLIntf, Xml.XMLDoc, Winapi.Windows, Winapi.ActiveX, IPTVCatalogSupport;

const
  MaximumManifestCharacters = 1024 * 1024;
  MaximumPreviewTimeMS: Int64 = 31536000000;
  MaximumImageSide = 8192;
  MaximumImagePixels: Int64 = SeekPreviewMaximumImagePixels;

type
  EPreviewParse = class(Exception);

procedure Fail(const Code: string);
begin raise EPreviewParse.Create(Code); end;

function CleanReference(const Value: string): Boolean;
begin
  Result := (Value <> '') and (Length(Value) <= 16384);
  if not Result then Exit;
  for var C in Value do
    if (C < ' ') or (C = #127) or CharInSet(C, ['"', '<', '>']) then Exit(False);
end;

function ValidSeekPreviewURL(const Value: string): Boolean;
begin
  Result := CleanReference(Value) and IsHTTPReference(Value) and
    (Pos('#', Value) = 0);
end;

function LocalBase(const Value: string): Boolean;
begin
  Result := (Value <> '') and not Value.Contains('://') and
    (Length(Value) <= 32700) and TPath.IsPathRooted(Value);
end;

function ResolveSeekPreviewURL(const BaseURL, Reference: string; out URL: string): Boolean;
begin
  Result := False; URL := '';
  if not CleanReference(Reference) or Reference.Contains('#') then Exit;
  try
    if ValidSeekPreviewURL(BaseURL) then
    begin
      URL := ResolveCatalogReference(BaseURL, Reference);
      Result := ValidSeekPreviewURL(URL) and
        (not StartsText('https://', BaseURL) or StartsText('https://', URL));
    end
    else if LocalBase(BaseURL) then
    begin
      // A sidecar may name only siblings/subdirectories. The IO layer must
      // additionally reject reparse points before opening any local result.
      if Reference.Contains(':') or TPath.IsPathRooted(Reference) or
        Reference.StartsWith('/') or Reference.StartsWith('\') then Exit;
      var Parent := IncludeTrailingPathDelimiter(TPath.GetFullPath(TPath.GetDirectoryName(BaseURL)));
      URL := TPath.GetFullPath(TPath.Combine(Parent, Reference.Replace('/', PathDelim)));
      Result := StartsText(Parent, URL) and (Length(URL) > Length(Parent));
    end;
  except Result := False; end;
  if not Result then URL := '';
end;

procedure CheckDocument(const Text: string);
begin
  if (Length(Text) < 1) or (Length(Text) > MaximumManifestCharacters) or
    Text.Contains(#0) then Fail('preview-manifest-size-or-encoding');
end;

function LinesOf(const Text: string): TStringList;
begin
  CheckDocument(Text);
  Result := TStringList.Create;
  try
    Result.Text := Text.Replace(#13#10, #10).Replace(#13, #10);
    if (Result.Count > 0) and (Result[0] <> '') and (Result[0][1] = #$FEFF) then
      Result[0] := Copy(Result[0], 2, MaxInt);
    for var Line in Result do
      if Length(Line) > 32768 then Fail('preview-manifest-line-too-long');
  except Result.Free; raise; end;
end;

function Natural(const Value: string; Minimum, Maximum: Int64; out Number: Int64): Boolean;
begin
  Result := False; Number := 0;
  if (Value = '') or (Length(Value) > 18) then Exit;
  for var C in Value do if not CharInSet(C, ['0'..'9']) then Exit;
  Result := TryStrToInt64(Value, Number) and (Number >= Minimum) and (Number <= Maximum);
end;

function Decimal(const Value: string; Maximum: Double; out Number: Double): Boolean;
begin
  Result := False; Number := 0;
  if (Value = '') or (Length(Value) > 32) then Exit;
  var Dots := 0;
  for var C in Value do
    if C = '.' then Inc(Dots) else if not CharInSet(C, ['0'..'9']) then Exit;
  if Dots > 1 then Exit;
  Result := TryStrToFloat(Value, Number, TFormatSettings.Invariant) and
    not IsNan(Number) and not IsInfinite(Number) and (Number > 0) and (Number <= Maximum);
end;

function TimeStamp(const Value: string; out TimeMS: Int64): Boolean;
var Parts: TArray<string>; Hours, Minutes, Seconds, Millis: Int64; A: Integer;
begin
  Result := False; TimeMS := 0; Hours := 0;
  Parts := Value.Split([':']);
  if not (Length(Parts) in [2, 3]) then Exit;
  A := 0;
  if Length(Parts) = 3 then
  begin
    if (Length(Parts[0]) < 2) or not Natural(Parts[0], 0, 8760, Hours) then Exit;
    A := 1;
  end;
  if (Length(Parts[A]) <> 2) or not Natural(Parts[A], 0, 59, Minutes) then Exit;
  var Last := Parts[A+1];
  if (Length(Last) <> 6) or (Last[3] <> '.') or
    not Natural(Copy(Last, 1, 2), 0, 59, Seconds) or
    not Natural(Copy(Last, 4, 3), 0, 999, Millis) then Exit;
  TimeMS := ((Hours * 60 + Minutes) * 60 + Seconds) * 1000 + Millis;
  Result := TimeMS <= MaximumPreviewTimeMS;
end;

function Dimensions(const Value: string; out Width, Height: Integer): Boolean;
var W, H: Int64; Parts: TArray<string>;
begin
  Result := False; Width := 0; Height := 0; Parts := Value.Split(['x']);
  if (Length(Parts) <> 2) or not Natural(Parts[0], 1, MaximumImageSide, W) or
    not Natural(Parts[1], 1, MaximumImageSide, H) then Exit;
  Width := Integer(W); Height := Integer(H); Result := W * H <= MaximumImagePixels;
end;

procedure AddCue(const List: TList<TSeekPreviewCue>; const Cue: TSeekPreviewCue);
begin
  if (Cue.StartMS < 0) or (Cue.EndMS <= Cue.StartMS) or
    (Cue.EndMS > MaximumPreviewTimeMS) or (Cue.URL = '') or
    (Cue.X < 0) or (Cue.Y < 0) or (Cue.Width < 0) or (Cue.Height < 0) or
    ((Cue.Width = 0) <> (Cue.Height = 0)) or
    (Int64(Cue.X) + Cue.Width > MaximumImageSide) or
    (Int64(Cue.Y) + Cue.Height > MaximumImageSide) or
    (Int64(Cue.Width) * Cue.Height > MaximumImagePixels) then Fail('preview-invalid-cue');
  if (List.Count > 0) and (Cue.StartMS < List.Last.EndMS) then Fail('preview-overlapping-cues');
  if List.Count >= SeekPreviewMaximumCues then Fail('preview-too-many-cues');
  List.Add(Cue);
end;

function FindSeekPreviewCue(const Track: TSeekPreviewTrack; TargetMS: Int64;
  out Cue: TSeekPreviewCue): Boolean;
var Lo, Hi, Mid: Integer;
begin
  Result := False; Cue := Default(TSeekPreviewCue);
  if (TargetMS < 0) or (Length(Track.Cues) > SeekPreviewMaximumCues) then Exit;
  Lo := 0; Hi := High(Track.Cues);
  while Lo <= Hi do
  begin
    Mid := Lo + (Hi - Lo) div 2;
    if TargetMS < Track.Cues[Mid].StartMS then Hi := Mid - 1
    else if TargetMS >= Track.Cues[Mid].EndMS then Lo := Mid + 1
    else begin Cue := Track.Cues[Mid]; Exit(True); end;
  end;
end;

function ParseSeekPreviewWebVTT(const Text, BaseURL: string;
  out Track: TSeekPreviewTrack; out ErrorText: string): Boolean;
var Lines: TStringList; Cues: TList<TSeekPreviewCue>; I, A: Integer; Cue: TSeekPreviewCue;
  Timing, Payload, Value, Fragment: string; Parts: TArray<string>; N: Int64;
begin
  Result := False; Track := Default(TSeekPreviewTrack); ErrorText := '';
  Lines := nil; Cues := TList<TSeekPreviewCue>.Create;
  try
    try
      Lines := LinesOf(Text);
      if (Lines.Count = 0) or not ((Lines[0] = 'WEBVTT') or
        Lines[0].StartsWith('WEBVTT ') or Lines[0].StartsWith('WEBVTT' + #9)) then Fail('preview-not-webvtt');
      I := 1;
      while (I < Lines.Count) and (Trim(Lines[I]) <> '') do
      begin
        if StartsText('X-TIMESTAMP-MAP', Trim(Lines[I])) then Fail('preview-unanchored-vtt-timestamp-map');
        Inc(I);
      end;
      while I < Lines.Count do
      begin
        while (I < Lines.Count) and (Trim(Lines[I]) = '') do Inc(I);
        if I >= Lines.Count then Break;
        Value := Trim(Lines[I]);
        if (Value = 'NOTE') or Value.StartsWith('NOTE ') or Value.StartsWith('NOTE' + #9) or
          (Value = 'STYLE') or (Value = 'REGION') then
        begin while (I < Lines.Count) and (Trim(Lines[I]) <> '') do Inc(I); Continue; end;
        if not Value.Contains('-->') then
        begin Inc(I); if I >= Lines.Count then Fail('preview-vtt-missing-time'); Value := Trim(Lines[I]); end;
        Timing := Value; Inc(I); A := Pos('-->', Timing);
        if A < 2 then Fail('preview-vtt-invalid-time');
        Cue := Default(TSeekPreviewCue);
        if not TimeStamp(Trim(Copy(Timing, 1, A - 1)), Cue.StartMS) then Fail('preview-vtt-invalid-time');
        Value := Trim(Copy(Timing, A + 3, MaxInt)); A := 1;
        while (A <= Length(Value)) and not CharInSet(Value[A], [' ', #9]) do Inc(A);
        if not TimeStamp(Copy(Value, 1, A - 1), Cue.EndMS) then Fail('preview-vtt-invalid-time');
        if (I >= Lines.Count) or (Trim(Lines[I]) = '') then Fail('preview-vtt-missing-image');
        Payload := Trim(Lines[I]); Inc(I);
        if (I < Lines.Count) and (Trim(Lines[I]) <> '') then Fail('preview-vtt-multiple-payload-lines');
        A := Pos('#', Payload);
        if A > 0 then
        begin
          Fragment := Copy(Payload, A + 1, MaxInt); Delete(Payload, A, MaxInt);
          if not Fragment.StartsWith('xywh=') then Fail('preview-vtt-invalid-crop');
          Fragment := Copy(Fragment, 6, MaxInt);
          if Fragment.StartsWith('pixel:') then Delete(Fragment, 1, 6);
          Parts := Fragment.Split([',']);
          if Length(Parts) <> 4 then Fail('preview-vtt-invalid-crop');
          for var J := 0 to 3 do
          begin
            if not Natural(Parts[J], Ord(J >= 2), MaximumImageSide, N) then Fail('preview-vtt-invalid-crop');
            case J of 0: Cue.X := Integer(N); 1: Cue.Y := Integer(N);
              2: Cue.Width := Integer(N); 3: Cue.Height := Integer(N); end;
          end;
        end;
        if not ResolveSeekPreviewURL(BaseURL, Payload, Cue.URL) then Fail('preview-invalid-reference');
        AddCue(Cues, Cue);
      end;
      if Cues.Count = 0 then Fail('preview-no-cues');
      Track.ID := 'vtt'; Track.ManifestURL := BaseURL; Track.Kind := ptkCues;
      Track.Cues := Cues.ToArray; Result := True;
    except on E: Exception do begin ErrorText := E.Message; Track := Default(TSeekPreviewTrack); end; end;
  finally Lines.Free; Cues.Free; end;
end;

function Attributes(const Text: string): TDictionary<string,string>;
var I, Start: Integer; Key, Value: string;
begin
  Result := TDictionary<string,string>.Create;
  try
    I := 1;
    while I <= Length(Text) do
    begin
      while (I <= Length(Text)) and (Text[I] = ' ') do Inc(I);
      Start := I;
      while (I <= Length(Text)) and (Text[I] <> '=') do Inc(I);
      if I > Length(Text) then Fail('preview-invalid-attributes');
      Key := Copy(Text, Start, I - Start);
      if (Key = '') or (Length(Key) > 64) or Result.ContainsKey(Key) then Fail('preview-invalid-attributes');
      for var C in Key do if not CharInSet(C, ['A'..'Z', '0'..'9', '-']) then Fail('preview-invalid-attributes');
      Inc(I); if I > Length(Text) then Fail('preview-invalid-attributes');
      if Text[I] = '"' then
      begin
        Inc(I); Start := I;
        while (I <= Length(Text)) and (Text[I] <> '"') do Inc(I);
        if I > Length(Text) then Fail('preview-invalid-attributes');
        Value := Copy(Text, Start, I - Start); Inc(I);
      end
      else
      begin
        Start := I;
        while (I <= Length(Text)) and (Text[I] <> ',') do Inc(I);
        Value := Trim(Copy(Text, Start, I - Start));
      end;
      if (Value = '') or (Length(Value) > 16384) then Fail('preview-invalid-attributes');
      Result.Add(Key, Value);
      if I <= Length(Text) then
      begin
        if Text[I] <> ',' then Fail('preview-invalid-attributes');
        Inc(I); if I > Length(Text) then Fail('preview-invalid-attributes');
      end;
    end;
  except Result.Free; raise; end;
end;

function Attribute(const Values: TDictionary<string,string>; const Name: string): string;
begin if not Values.TryGetValue(Name, Result) then Result := ''; end;

function ImageCodecs(const Value: string): Boolean;
begin
  Result := False;
  if (Value = '') or (Length(Value) > 64) then Exit;
  var Parts := Value.Split([',']);
  if Length(Parts) > 4 then Exit;
  for var Part in Parts do if not MatchText(Trim(Part), ['jpeg', 'png']) then Exit;
  Result := True;
end;

function ParseSeekPreviewHLS(const Text, BaseURL: string;
  out Tracks: TArray<TSeekPreviewTrack>; out ErrorText: string): Boolean;
var Lines: TStringList; Cues: TList<TSeekPreviewCue>; Candidates: TList<TSeekPreviewTrack>;
  Attr: TDictionary<string,string>; Track: TSeekPreviewTrack; Cue: TSeekPreviewCue;
  Images, EndList, Gap, HasTiles, HasDuration: Boolean; Cursor, Duration, TileDuration, Finish: Double;
  W, H, Columns, Rows, I: Integer; Value, URL, Codec: string;
begin
  Result := False; Tracks := nil; ErrorText := '';
  Lines := nil; Cues := TList<TSeekPreviewCue>.Create; Candidates := TList<TSeekPreviewTrack>.Create;
  try
    try
      Lines := LinesOf(Text);
      if (Lines.Count = 0) or (Trim(Lines[0]) <> '#EXTM3U') then Fail('preview-not-hls');
      Images := False; EndList := False; Gap := False; HasTiles := False; HasDuration := False;
      Cursor := 0; Duration := 0; TileDuration := 0; W := 0; H := 0; Columns := 1; Rows := 1;
      for I := 1 to Lines.Count - 1 do
      begin
        Value := Trim(Lines[I]); if Value = '' then Continue;
        if Value = '#EXT-X-IMAGES-ONLY' then Images := True
        else if Value = '#EXT-X-ENDLIST' then EndList := True
        else if Value = '#EXT-X-GAP' then Gap := True
        else if Value.StartsWith('#EXT-X-IMAGE-STREAM-INF:') then
        begin
          Attr := Attributes(Copy(Value, Length('#EXT-X-IMAGE-STREAM-INF:') + 1, MaxInt));
          try
            Codec := LowerCase(Attribute(Attr, 'CODECS'));
            if not ImageCodecs(Codec) then Continue;
            if not Dimensions(Attribute(Attr, 'RESOLUTION'), W, H) then Continue;
            if not ResolveSeekPreviewURL(BaseURL, Attribute(Attr, 'URI'), URL) then Continue;
            if Candidates.Count >= SeekPreviewMaximumTracks then Continue;
            Track := Default(TSeekPreviewTrack); Track.ID := 'hls-image-' + IntToStr(Candidates.Count);
            Track.ManifestURL := URL; Track.Kind := ptkHLS; Candidates.Add(Track);
          finally Attr.Free; end;
        end
        else if Value.StartsWith('#EXTINF:') then
        begin
          if HasDuration then Fail('preview-hls-missing-image');
          Value := Copy(Value, 9, MaxInt); var Comma := Pos(',', Value);
          if Comma > 0 then Delete(Value, Comma, MaxInt);
          if not Decimal(Value, MaximumPreviewTimeMS / 1000, Duration) then Fail('preview-hls-invalid-duration');
          HasDuration := True;
        end
        else if Value.StartsWith('#EXT-X-TILES:') then
        begin
          if HasTiles then Fail('preview-hls-duplicate-tiles');
          Attr := Attributes(Copy(Value, Length('#EXT-X-TILES:') + 1, MaxInt));
          try
            if not Dimensions(Attribute(Attr, 'RESOLUTION'), W, H) or
              not Dimensions(Attribute(Attr, 'LAYOUT'), Columns, Rows) or
              (Columns > 64) or (Rows > 64) or
              (Int64(W) * Columns > MaximumImageSide) or
              (Int64(H) * Rows > MaximumImageSide) or
              (Int64(W) * H * Columns * Rows > MaximumImagePixels) or
              not Decimal(Attribute(Attr, 'DURATION'), MaximumPreviewTimeMS / 1000, TileDuration) then
              Fail('preview-hls-invalid-tiles');
            HasTiles := True;
          finally Attr.Free; end;
        end
        else if Value.StartsWith('#EXT-X-KEY:') then
        begin
          Attr := Attributes(Copy(Value, 12, MaxInt));
          try if Attribute(Attr, 'METHOD') <> 'NONE' then Fail('preview-encrypted-images-not-supported');
          finally Attr.Free; end;
        end
        else if Value.StartsWith('#EXT-X-BYTERANGE:') or Value.StartsWith('#EXT-X-MAP:') then
          Fail('preview-image-range-or-map-not-supported')
        else if Value.StartsWith('#') then Continue
        else if Images then
        begin
          if not HasDuration or not ResolveSeekPreviewURL(BaseURL, Value, URL) then Fail('preview-hls-invalid-image');
          Finish := Cursor + Duration;
          if Finish * 1000 > MaximumPreviewTimeMS then Fail('preview-hls-duration-too-long');
          if not Gap then
          begin
            if not HasTiles then begin Columns := 1; Rows := 1; W := 0; H := 0; TileDuration := Duration; end;
            for var J := 0 to Columns * Rows - 1 do
            begin
              var StartSeconds := Cursor + J * TileDuration;
              if StartSeconds >= Finish then Break;
              Cue := Default(TSeekPreviewCue); Cue.URL := URL;
              Cue.StartMS := Round(StartSeconds * 1000);
              if J = Columns * Rows - 1 then Cue.EndMS := Round(Finish * 1000)
              else Cue.EndMS := Round(Min(Finish, StartSeconds + TileDuration) * 1000);
              Cue.X := (J mod Columns) * W; Cue.Y := (J div Columns) * H; Cue.Width := W; Cue.Height := H;
              AddCue(Cues, Cue);
            end;
          end;
          Cursor := Finish; HasDuration := False; HasTiles := False; Gap := False;
        end;
      end;
      if Images then
      begin
        if not EndList then Fail('preview-live-image-timeline-unanchored');
        if HasDuration or HasTiles or (Cues.Count = 0) then Fail('preview-hls-incomplete-image-playlist');
        Track := Default(TSeekPreviewTrack); Track.ID := 'hls-images'; Track.Kind := ptkCues;
        Track.ManifestURL := BaseURL; Track.Cues := Cues.ToArray; Tracks := [Track];
      end
      else
      begin
        if Candidates.Count = 0 then Fail('preview-hls-no-image-track');
        Tracks := Candidates.ToArray;
      end;
      Result := True;
    except on E: Exception do begin ErrorText := E.Message; Tracks := nil; end; end;
  finally Lines.Free; Cues.Free; Candidates.Free; end;
end;

function NodeName(const Node: IXMLNode): string;
begin
  Result := ''; if Node = nil then Exit;
  Result := Node.LocalName;
  if Result = '' then
  begin
    Result := Node.NodeName; var P := Pos(':', Result);
    if P > 0 then Delete(Result, 1, P);
  end;
end;

function Child(const Node: IXMLNode; const Name: string): IXMLNode;
begin
  Result := nil; if Node = nil then Exit;
  for var I := 0 to Node.ChildNodes.Count - 1 do
    if NodeName(Node.ChildNodes[I]) = Name then Exit(Node.ChildNodes[I]);
end;

function XMLAttribute(const Node: IXMLNode; const Name: string): string;
begin
  Result := '';
  if (Node <> nil) and Node.HasAttribute(Name) then Result := VarToStr(Node.Attributes[Name]);
end;

function InheritedAttribute(const Nodes: TArray<IXMLNode>; const Name: string;
  const DefaultValue: string = ''): string;
begin
  for var I := High(Nodes) downto 0 do
    if (Nodes[I] <> nil) and Nodes[I].HasAttribute(Name) then Exit(XMLAttribute(Nodes[I], Name));
  Result := DefaultValue;
end;

function XMLDuration(const Value: string; out TimeMS: Int64): Boolean;
var I, Start, Order, LastOrder: Integer; InTime, Any: Boolean; Part, Total: Double; UnitChar: Char;
begin
  Result := False; TimeMS := 0;
  if (Length(Value) < 3) or (Length(Value) > 80) or (Value[1] <> 'P') then Exit;
  I := 2; Total := 0; LastOrder := 0; InTime := False; Any := False;
  while I <= Length(Value) do
  begin
    if Value[I] = 'T' then
    begin if InTime then Exit; InTime := True; Inc(I); if I > Length(Value) then Exit; end;
    Start := I;
    while (I <= Length(Value)) and CharInSet(Value[I], ['0'..'9', '.']) do Inc(I);
    if (I = Start) or (I > Length(Value)) then Exit;
    if not TryStrToFloat(Copy(Value, Start, I - Start), Part, TFormatSettings.Invariant) or
      IsNan(Part) or IsInfinite(Part) or (Part < 0) or (Part > 31536000) then Exit;
    UnitChar := Value[I]; Inc(I); Order := 0;
    case UnitChar of
      'D': if not InTime then begin Part := Part * 86400; Order := 1; end;
      'H': if InTime then begin Part := Part * 3600; Order := 2; end;
      'M': if InTime then begin Part := Part * 60; Order := 3; end;
      'S': if InTime then Order := 4;
    end;
    if (Order = 0) or (Order <= LastOrder) then Exit;
    LastOrder := Order; Any := True; Total := Total + Part;
    if Total * 1000 > MaximumPreviewTimeMS then Exit;
  end;
  TimeMS := Round(Total * 1000); Result := Any;
end;

procedure CheckXMLShape(const Text: string);
var I, J, Depth, Nodes: Integer; Quote: Char; Closing: Boolean;
begin
  CheckDocument(Text); I := 1; Depth := 0; Nodes := 0;
  while I <= Length(Text) do
  begin
    if Text[I] <> '<' then begin Inc(I); Continue; end;
    if Copy(Text, I, 4) = '<!--' then
    begin
      J := PosEx('-->', Text, I + 4); if J = 0 then Fail('preview-invalid-xml');
      I := J + 3; Continue;
    end;
    if Copy(Text, I, 2) = '<!' then Fail('preview-xml-declarations-not-supported');
    if Copy(Text, I, 2) = '<?' then
    begin
      J := PosEx('?>', Text, I + 2); if J = 0 then Fail('preview-invalid-xml');
      I := J + 2; Continue;
    end;
    Closing := Copy(Text, I, 2) = '</'; Quote := #0; J := I + 1;
    while J <= Length(Text) do
    begin
      if Quote <> #0 then begin if Text[J] = Quote then Quote := #0; end
      else if CharInSet(Text[J], ['"', #39]) then Quote := Text[J]
      else if Text[J] = '>' then Break;
      Inc(J);
    end;
    if J > Length(Text) then Fail('preview-invalid-xml');
    if Closing then Dec(Depth)
    else
    begin
      Inc(Nodes);
      if (J < 2) or (Text[J-1] <> '/') then Inc(Depth);
    end;
    if (Depth < 0) or (Depth > 32) or (Nodes > 50000) then Fail('preview-xml-complexity-limit');
    I := J + 1;
  end;
  if Depth <> 0 then Fail('preview-invalid-xml');
end;

function BaseAt(const ParentURL: string; const Node: IXMLNode): string;
var B: IXMLNode;
begin
  Result := ParentURL; B := Child(Node, 'BaseURL');
  if B = nil then Exit;
  if not ResolveSeekPreviewURL(ParentURL, Trim(B.Text), Result) then Fail('preview-invalid-dash-base');
end;

function SafeTemplateID(const Value: string): Boolean;
begin
  Result := (Value <> '') and (Length(Value) <= 128);
  if not Result then Exit;
  for var C in Value do if not CharInSet(C, ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then Exit(False);
end;

function ExpandTemplate(const Template, RepresentationID: string;
  Number, Time, Bandwidth: Int64): string;
var I, J, P, Width: Integer; Token, Digits, Value: string; N: Int64;
begin
  Result := ''; I := 1;
  if (Template = '') or (Length(Template) > 16384) then Fail('preview-invalid-dash-template');
  while I <= Length(Template) do
  begin
    if Template[I] <> '$' then begin Result := Result + Template[I]; Inc(I); Continue; end;
    if (I < Length(Template)) and (Template[I+1] = '$') then
    begin Result := Result + '$'; Inc(I, 2); Continue; end;
    J := PosEx('$', Template, I + 1); if J = 0 then Fail('preview-invalid-dash-template');
    Token := Copy(Template, I + 1, J - I - 1); I := J + 1; Width := 0;
    P := Pos('%', Token);
    if P > 0 then
    begin
      Digits := Copy(Token, P + 1, MaxInt); Delete(Token, P, MaxInt);
      if (Length(Digits) < 3) or (Digits[1] <> '0') or (Digits[Length(Digits)] <> 'd') or
        not Natural(Copy(Digits, 2, Length(Digits) - 2), 1, 20, N) then Fail('preview-invalid-dash-template-padding');
      Width := Integer(N);
    end;
    if Token = 'RepresentationID' then
    begin if (Width <> 0) or not SafeTemplateID(RepresentationID) then Fail('preview-invalid-dash-id'); Value := RepresentationID; end
    else if Token = 'Number' then Value := IntToStr(Number)
    else if Token = 'Time' then Value := IntToStr(Time)
    else if Token = 'Bandwidth' then Value := IntToStr(Bandwidth)
    else Fail('preview-unknown-dash-template-token');
    if Length(Value) < Width then Value := StringOfChar('0', Width - Length(Value)) + Value;
    Result := Result + Value;
    if Length(Result) > 16384 then Fail('preview-dash-template-too-long');
  end;
end;

procedure BuildDASHRepresentation(const Parents: TArray<IXMLNode>; const BaseURL: string;
  PeriodStart, PeriodDuration: Int64; const Cues: TList<TSeekPreviewCue>);
var Templates, Lists: TArray<IXMLNode>; Nodes: TArray<IXMLNode>; Timeline, SegmentList: IXMLNode;
  Addressing, Width, Height, Columns, Rows, TileWidth, TileHeight, Visited: Integer;
  Scale, PTO, SegmentDuration, StartNumber, Bandwidth, Current, Number, PeriodEndTicks: Int64;
  RepresentationID, MediaTemplate, Value, URL, MIME: string;
  Segments: TList<IXMLNode>;
  procedure Sheet(const Reference: string; BeginTick, DurationTick, LimitTick: Int64);
  var Cue: TSeekPreviewCue; BeginMS, EndMS, PerTile: Double;
  begin
    if not ResolveSeekPreviewURL(URL, Reference, Cue.URL) then Fail('preview-invalid-dash-image');
    BeginMS := (BeginTick - PTO) * (1000.0 / Scale);
    EndMS := Min((BeginTick + DurationTick - PTO) * (1000.0 / Scale), PeriodDuration);
    if LimitTick >= 0 then EndMS := Min(EndMS, (LimitTick - PTO) * (1000.0 / Scale));
    PerTile := DurationTick * (1000.0 / Scale) / (Columns * Rows);
    for var K := 0 to Columns * Rows - 1 do
    begin
      var A := Max(0.0, BeginMS + K * PerTile);
      var B := Min(EndMS, BeginMS + (K + 1) * PerTile);
      if B <= A then Continue;
      Cue.StartMS := PeriodStart + Round(A); Cue.EndMS := PeriodStart + Round(B);
      Cue.X := (K mod Columns) * TileWidth; Cue.Y := (K div Columns) * TileHeight;
      Cue.Width := TileWidth; Cue.Height := TileHeight;
      if Cue.EndMS > Cue.StartMS then AddCue(Cues, Cue);
    end;
  end;
  procedure Segment(BeginTick, DurationTick, LimitTick: Int64);
  var Ref: string;
  begin
    if (DurationTick <= 0) or (BeginTick < 0) or
      (BeginTick > 9000000000000000 - DurationTick) then Fail('preview-invalid-dash-segment-time');
    if Addressing = 1 then Ref := ExpandTemplate(MediaTemplate, RepresentationID, Number, BeginTick, Bandwidth)
    else
    begin
      var Index := Number - StartNumber;
      if (Index < 0) or (Index >= Segments.Count) then Fail('preview-dash-segment-list-mismatch');
      if XMLAttribute(Segments[Integer(Index)], 'mediaRange') <> '' then Fail('preview-dash-image-range-not-supported');
      Ref := XMLAttribute(Segments[Integer(Index)], 'media');
    end;
    Sheet(Ref, BeginTick, DurationTick, LimitTick); Inc(Number); Inc(Visited);
    if Visited > SeekPreviewMaximumCues then Fail('preview-too-many-dash-segments');
  end;
begin
  if PeriodDuration <= 0 then Fail('preview-dash-missing-period-duration');
  URL := BaseURL; RepresentationID := XMLAttribute(Parents[High(Parents)], 'id');
  MIME := LowerCase(InheritedAttribute(Parents, 'mimeType'));
  if MIME = '' then
  begin
    if InheritedAttribute(Parents, 'contentType') <> 'image' then Fail('preview-dash-not-image');
    Value := LowerCase(InheritedAttribute(Parents, 'codecs'));
    if (Value <> '') and not ImageCodecs(Value) then Fail('preview-dash-image-codec-not-supported');
  end
  else if not MatchText(MIME, ['image/jpeg', 'image/png']) then Fail('preview-dash-image-mime-not-supported');
  for var Parent in Parents do
  begin
    if Child(Parent, 'ContentProtection') <> nil then Fail('preview-dash-encrypted-image');
    URL := BaseAt(URL, Parent);
  end;
  var N: Int64;
  if not Natural(InheritedAttribute(Parents, 'width'), 1, MaximumImageSide, N) then Fail('preview-dash-image-width');
  Width := Integer(N);
  if not Natural(InheritedAttribute(Parents, 'height'), 1, MaximumImageSide, N) then Fail('preview-dash-image-height');
  Height := Integer(N);
  if Int64(Width) * Height > MaximumImagePixels then Fail('preview-dash-image-too-large');
  Columns := 1; Rows := 1;
  for var Parent in Parents do if Parent <> nil then
    for var I := 0 to Parent.ChildNodes.Count - 1 do
    begin
      var PropertyNode := Parent.ChildNodes[I];
      if NodeName(PropertyNode) <> 'EssentialProperty' then Continue;
      var Scheme := XMLAttribute(PropertyNode, 'schemeIdUri');
      if MatchText(Scheme, ['http://dashif.org/guidelines/thumbnail_tile',
        'http://dashif.org/thumbnail_tile', 'urn:mpeg:dash:thumbnails:2014']) then
      begin
        if not Dimensions(XMLAttribute(PropertyNode, 'value'), Columns, Rows) or
          (Columns > 64) or (Rows > 64) then Fail('preview-dash-invalid-grid');
      end
      else Fail('preview-dash-essential-property-not-supported');
    end;
  if (Width mod Columns <> 0) or (Height mod Rows <> 0) then Fail('preview-dash-nonintegral-grid');
  TileWidth := Width div Columns; TileHeight := Height div Rows;
  SetLength(Templates, Length(Parents)); SetLength(Lists, Length(Parents)); Addressing := 0;
  for var I := 0 to High(Parents) do
  begin
    Templates[I] := Child(Parents[I], 'SegmentTemplate'); Lists[I] := Child(Parents[I], 'SegmentList');
    if (Templates[I] <> nil) and (Lists[I] <> nil) then Fail('preview-dash-ambiguous-addressing');
    if Templates[I] <> nil then Addressing := 1;
    if Lists[I] <> nil then Addressing := 2;
    if Child(Parents[I], 'SegmentBase') <> nil then Fail('preview-dash-segment-base-not-supported');
  end;
  Segments := TList<IXMLNode>.Create;
  try
    if Addressing = 0 then
    begin
      // One explicit BaseURL image can describe one sheet for the whole Period.
      if URL = BaseURL then Fail('preview-dash-missing-image-address');
      var Cue := Default(TSeekPreviewCue);
      for var K := 0 to Columns * Rows - 1 do
      begin
        Cue.URL := URL; Cue.StartMS := PeriodStart + Round(K * (PeriodDuration / (Columns * Rows)));
        Cue.EndMS := PeriodStart + Round((K + 1) * (PeriodDuration / (Columns * Rows)));
        Cue.X := (K mod Columns) * TileWidth; Cue.Y := (K div Columns) * TileHeight;
        Cue.Width := TileWidth; Cue.Height := TileHeight; AddCue(Cues, Cue);
      end;
      Exit;
    end;
    if Addressing = 1 then Nodes := Templates else Nodes := Lists;
    if not Natural(InheritedAttribute(Nodes, 'timescale', '1'), 1, 1000000000, Scale) or
      not Natural(InheritedAttribute(Nodes, 'presentationTimeOffset', '0'), 0, 9000000000000000, PTO) or
      not Natural(InheritedAttribute(Nodes, 'startNumber', '1'), 0, 1000000000, StartNumber) then Fail('preview-dash-invalid-timescale');
    var EndTicks := PeriodDuration * (Scale / 1000.0) + PTO;
    if EndTicks > 9000000000000000 then Fail('preview-dash-time-overflow');
    PeriodEndTicks := Ceil(EndTicks);
    if not Natural(InheritedAttribute(Parents, 'bandwidth', '0'), 0, 1000000000000, Bandwidth) then Fail('preview-dash-invalid-bandwidth');
    MediaTemplate := InheritedAttribute(Nodes, 'media'); Timeline := nil; SegmentList := nil;
    for var I := High(Nodes) downto 0 do
    begin
      if (Timeline = nil) and (Child(Nodes[I], 'SegmentTimeline') <> nil) then Timeline := Child(Nodes[I], 'SegmentTimeline');
      if (Addressing = 2) and (SegmentList = nil) and (Child(Nodes[I], 'SegmentURL') <> nil) then SegmentList := Nodes[I];
    end;
    if Addressing = 2 then
    begin
      if SegmentList = nil then Fail('preview-dash-empty-segment-list');
      for var I := 0 to SegmentList.ChildNodes.Count - 1 do
        if NodeName(SegmentList.ChildNodes[I]) = 'SegmentURL' then
        begin
          if Segments.Count >= SeekPreviewMaximumCues then Fail('preview-too-many-dash-segments');
          Segments.Add(SegmentList.ChildNodes[I]);
        end;
    end;
    Current := 0; Number := StartNumber; Visited := 0;
    if Timeline <> nil then
    begin
      for var I := 0 to Timeline.ChildNodes.Count - 1 do
      begin
        var S := Timeline.ChildNodes[I]; if NodeName(S) <> 'S' then Continue;
        if S.HasAttribute('t') and not Natural(XMLAttribute(S, 't'), 0, 9000000000000000, Current) then Fail('preview-dash-invalid-timeline');
        if not Natural(XMLAttribute(S, 'd'), 1, 9000000000000000, SegmentDuration) then Fail('preview-dash-invalid-timeline');
        var Repeats: Int64 := 0; var LimitTick: Int64 := PeriodEndTicks;
        Value := XMLAttribute(S, 'r');
        if Value = '-1' then
        begin
          for var J := I + 1 to Timeline.ChildNodes.Count - 1 do
            if NodeName(Timeline.ChildNodes[J]) = 'S' then
            begin
              if not Natural(XMLAttribute(Timeline.ChildNodes[J], 't'), 0, 9000000000000000, LimitTick) then
                Fail('preview-dash-unbounded-repeat');
              Break;
            end;
          if LimitTick <= Current then Fail('preview-dash-invalid-repeat-bound');
          Repeats := (LimitTick - Current - 1) div SegmentDuration;
        end
        else if (Value <> '') and not Natural(Value, 0, SeekPreviewMaximumCues, Repeats) then Fail('preview-dash-invalid-repeat');
        if (Repeats >= SeekPreviewMaximumCues) or
          (Repeats + 1 > (9000000000000000 - Current) div SegmentDuration) then Fail('preview-dash-timeline-overflow');
        for var J := Int64(0) to Repeats do
        begin Segment(Current, SegmentDuration, LimitTick); Inc(Current, SegmentDuration); end;
      end;
    end
    else
    begin
      if not Natural(InheritedAttribute(Nodes, 'duration'), 1, 9000000000000000, SegmentDuration) then Fail('preview-dash-missing-segment-duration');
      // A large PTO does not require enumerating invisible preceding images.
      if Addressing = 1 then
      begin Current := (PTO div SegmentDuration) * SegmentDuration; Inc(Number, Current div SegmentDuration); end;
      var Count := (PeriodEndTicks - Current + SegmentDuration - 1) div SegmentDuration;
      if Addressing = 2 then Count := Segments.Count;
      if (Count < 1) or (Count > SeekPreviewMaximumCues) then Fail('preview-too-many-dash-segments');
      for var I := Int64(0) to Count - 1 do
      begin Segment(Current, SegmentDuration, PeriodEndTicks); Inc(Current, SegmentDuration); end;
    end;
    if (Addressing = 2) and (Number - StartNumber <> Segments.Count) then Fail('preview-dash-segment-list-mismatch');
  finally Segments.Free; end;
end;

function ParseSeekPreviewDASHDocument(const Text, BaseURL: string;
  out Tracks: TArray<TSeekPreviewTrack>; out ErrorText: string): Boolean;
var Doc: IXMLDocument; Root, Period, Adaptation, Representation: IXMLNode;
  Periods: TList<IXMLNode>; Results: TList<TSeekPreviewTrack>; Cues: TList<TSeekPreviewCue>;
  IDs: TDictionary<string,Integer>; PeriodStart, PeriodDuration, Total, PreviousEnd, NextStart: Int64;
  AIndex, RIndex, Slot: Integer; Key, Value: string; Track: TSeekPreviewTrack;
begin
  Result := False; Tracks := nil; ErrorText := ''; Doc := nil;
  Periods := TList<IXMLNode>.Create; Results := TList<TSeekPreviewTrack>.Create;
  Cues := TList<TSeekPreviewCue>.Create; IDs := TDictionary<string,Integer>.Create;
  try
    try
      CheckXMLShape(Text);
      Doc := NewXMLDocument; Doc.ParseOptions := []; Doc.LoadFromXML(Text); Doc.Active := True;
      Root := Doc.DocumentElement;
      if NodeName(Root) <> 'MPD' then Fail('preview-not-dash');
      Value := XMLAttribute(Root, 'type');
      if (Value <> '') and (Value <> 'static') then Fail('preview-dynamic-dash-timeline-unanchored');
      Total := 0; Value := XMLAttribute(Root, 'mediaPresentationDuration');
      if (Value <> '') and not XMLDuration(Value, Total) then Fail('preview-dash-invalid-duration');
      for var I := 0 to Root.ChildNodes.Count - 1 do
        if NodeName(Root.ChildNodes[I]) = 'Period' then
        begin if Periods.Count >= 128 then Fail('preview-too-many-dash-periods'); Periods.Add(Root.ChildNodes[I]); end;
      PreviousEnd := 0;
      for var P := 0 to Periods.Count - 1 do
      begin
        Period := Periods[P]; PeriodStart := PreviousEnd;
        Value := XMLAttribute(Period, 'start');
        if (Value <> '') and not XMLDuration(Value, PeriodStart) then Fail('preview-dash-invalid-period-start');
        if PeriodStart < PreviousEnd then Fail('preview-dash-overlapping-periods');
        PeriodDuration := 0; Value := XMLAttribute(Period, 'duration');
        if Value <> '' then
        begin if not XMLDuration(Value, PeriodDuration) then Fail('preview-dash-invalid-period-duration'); end
        else if P + 1 < Periods.Count then
        begin
          if not XMLDuration(XMLAttribute(Periods[P+1], 'start'), NextStart) or (NextStart <= PeriodStart) then
            Fail('preview-dash-ambiguous-period-duration');
          PeriodDuration := NextStart - PeriodStart;
        end
        else if Total > PeriodStart then PeriodDuration := Total - PeriodStart;
        if (PeriodDuration <= 0) or (PeriodStart > MaximumPreviewTimeMS - PeriodDuration) or
          ((Total > 0) and (PeriodStart + PeriodDuration > Total)) then Fail('preview-dash-period-out-of-range');
        PreviousEnd := PeriodStart + PeriodDuration; AIndex := 0;
        for var A := 0 to Period.ChildNodes.Count - 1 do
        begin
          Adaptation := Period.ChildNodes[A]; if NodeName(Adaptation) <> 'AdaptationSet' then Continue;
          Inc(AIndex); RIndex := 0;
          for var R := 0 to Adaptation.ChildNodes.Count - 1 do
          begin
            Representation := Adaptation.ChildNodes[R]; if NodeName(Representation) <> 'Representation' then Continue;
            Inc(RIndex); Key := 'dash-image-' + IntToStr(AIndex) + '-' + IntToStr(RIndex);
            if not IDs.TryGetValue(Key, Slot) and (Results.Count >= SeekPreviewMaximumTracks) then Continue;
            Cues.Clear;
            try
              BuildDASHRepresentation([Root, Period, Adaptation, Representation], BaseURL, PeriodStart, PeriodDuration, Cues);
              if Cues.Count = 0 then Continue;
              if IDs.TryGetValue(Key, Slot) then
              begin
                Track := Results[Slot];
                if (Length(Track.Cues) + Cues.Count > SeekPreviewMaximumCues) or
                  ((Length(Track.Cues) > 0) and (Cues[0].StartMS < Track.Cues[High(Track.Cues)].EndMS)) then Continue;
                Track.Cues := Track.Cues + Cues.ToArray; Results[Slot] := Track;
              end
              else
              begin
                Track := Default(TSeekPreviewTrack); Track.ID := Key; Track.ManifestURL := BaseURL;
                Track.Kind := ptkCues; Track.Cues := Cues.ToArray;
                IDs.Add(Key, Results.Count); Results.Add(Track);
              end;
            except on E: EPreviewParse do Continue; end;
          end;
        end;
      end;
      if Results.Count = 0 then Fail('preview-dash-no-supported-image-track');
      Tracks := Results.ToArray; Result := True;
    except
      on E: EPreviewParse do begin ErrorText := E.Message; Tracks := nil; end;
      on E: Exception do begin ErrorText := 'preview-invalid-dash-document'; Tracks := nil; end;
    end;
  finally
    // DOM nodes are COM interfaces too. Release every retained node before
    // balancing our apartment initialization, including locals finalized only
    // after this finally block if left assigned.
    Representation := nil; Adaptation := nil; Period := nil; Root := nil;
    Periods.Free; Doc := nil; IDs.Free; Cues.Free; Results.Free;
  end;
end;

function ParseSeekPreviewDASH(const Text, BaseURL: string;
  out Tracks: TArray<TSeekPreviewTrack>; out ErrorText: string): Boolean;
begin
  var Apartment := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if Failed(Apartment) and (Apartment <> RPC_E_CHANGED_MODE) then
  begin
    Tracks := nil;
    ErrorText := 'preview-xml-runtime-unavailable';
    Exit(False);
  end;
  try
    // Compiler-generated DOM interface temporaries finalize with this call.
    Result := ParseSeekPreviewDASHDocument(Text, BaseURL, Tracks, ErrorText);
  finally
    if Succeeded(Apartment) then CoUninitialize;
  end;
end;

end.
