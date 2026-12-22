unit LrcLyrics;

// Synced lyrics (.lrc): [mm:ss.xx] lines, several time tags per line, [offset:+/-ms].
// Enhanced word tags (<mm:ss.xx>) are removed. Files up to 1 MB; UTF-8 (BOM or not)
// with an ANSI fallback, like SrtTools.

interface

uses System.SysUtils;

type
  TLrcLine = record
    TimeMs: Int64;
    Text: string;
  end;
  TLrcLyrics = TArray<TLrcLine>;

function ParseLrc(const Text: string): TLrcLyrics;
function LoadLrcFile(const FileName: string): TLrcLyrics;
// Index of the line shown at TimeMs (-1 before the first line).
function LrcLineAt(const Lyrics: TLrcLyrics; TimeMs: Int64): Integer;
// <media>.lrc beside the file, or in a "Lyrics" subfolder. '' when none.
function FindLrcFor(const MediaPath: string): string;

implementation

uses System.Classes, System.IOUtils, System.Generics.Collections, System.Generics.Defaults;

function ParseTag(const Tag: string; out Ms: Int64): Boolean;
// mm:ss, mm:ss.x, mm:ss.xx, mm:ss.xxx (also ':' as the fraction separator)
begin
  Result := False;
  var C := Pos(':', Tag);
  if C < 2 then Exit;
  var MinS := Copy(Tag, 1, C - 1);
  var Rest := Copy(Tag, C + 1, MaxInt);
  var SecS := Rest; var FracS := '';
  var D := Pos('.', Rest);
  if D = 0 then D := Pos(':', Rest);
  if D > 0 then begin SecS := Copy(Rest, 1, D - 1); FracS := Copy(Rest, D + 1, MaxInt); end;
  var M, S, F: Integer;
  if not TryStrToInt(MinS, M) or not TryStrToInt(SecS, S) or (M < 0) or (S < 0) or (S > 59) then Exit;
  F := 0;
  if FracS <> '' then
  begin
    if (Length(FracS) > 3) or not TryStrToInt(FracS, F) then Exit;
    while Length(FracS) < 3 do begin FracS := FracS + '0'; F := F * 10; end;
  end;
  Ms := (Int64(M) * 60 + S) * 1000 + F;
  Result := True;
end;

function StripWordTags(const S: string): string;
begin
  Result := '';
  var I := 1;
  while I <= Length(S) do
  begin
    if S[I] = '<' then
    begin
      var J := I + 1;
      while (J <= Length(S)) and (S[J] <> '>') do Inc(J);
      var Ms: Int64;
      if (J <= Length(S)) and ParseTag(Copy(S, I + 1, J - I - 1), Ms) then begin I := J + 1; Continue; end;
    end;
    Result := Result + S[I];
    Inc(I);
  end;
  Result := Trim(Result);
end;

function ParseLrc(const Text: string): TLrcLyrics;
var L: TList<TLrcLine>; Offset: Int64;
begin
  L := TList<TLrcLine>.Create;
  try
    Offset := 0;
    for var Raw in Text.Split([#13#10, #10, #13]) do
    begin
      var S := Trim(Raw);
      var Times: TArray<Int64> := nil;
      while S.StartsWith('[') do
      begin
        var E := Pos(']', S);
        if E = 0 then Break;
        var Tag := Copy(S, 2, E - 2);
        var Ms: Int64;
        if ParseTag(Tag, Ms) then Times := Times + [Ms]
        else if SameText(Copy(Tag, 1, 7), 'offset:') then
        begin
          var V: Integer;
          if TryStrToInt(Trim(Copy(Tag, 8, MaxInt)), V) then Offset := V;
        end;
        S := TrimLeft(Copy(S, E + 1, MaxInt));
      end;
      if Length(Times) = 0 then Continue;
      var Line := StripWordTags(S);
      for var T in Times do
      begin
        var Item: TLrcLine;
        Item.TimeMs := T; Item.Text := Line;
        L.Add(Item);
      end;
    end;
    // [offset:+N] shows lines N ms earlier (LRC convention).
    for var I := 0 to L.Count - 1 do
    begin
      var Item := L[I];
      Item.TimeMs := Item.TimeMs - Offset;
      if Item.TimeMs < 0 then Item.TimeMs := 0;
      L[I] := Item;
    end;
    L.Sort(TComparer<TLrcLine>.Construct(
      function(const A, B: TLrcLine): Integer
      begin
        if A.TimeMs < B.TimeMs then Result := -1 else if A.TimeMs > B.TimeMs then Result := 1 else Result := 0;
      end));
    Result := L.ToArray;
  finally L.Free; end;
end;

function LoadLrcFile(const FileName: string): TLrcLyrics;
begin
  Result := nil;
  if not TFile.Exists(FileName) then Exit;
  var Bytes := TFile.ReadAllBytes(FileName);
  if Length(Bytes) > 1024 * 1024 then raise EInOutError.Create('The lyrics file is too large.');
  var Enc: TEncoding := nil;
  var Skip := TEncoding.GetBufferEncoding(Bytes, Enc, TEncoding.UTF8);
  var Text: string;
  try
    Text := TEncoding.UTF8.GetString(Bytes, Skip, Length(Bytes) - Skip);
    if (Skip = 0) and (TEncoding.UTF8.GetByteCount(Text) <> Length(Bytes)) then
      Text := TEncoding.ANSI.GetString(Bytes);
    if Skip > 0 then Text := Enc.GetString(Bytes, Skip, Length(Bytes) - Skip);
  except
    Text := TEncoding.ANSI.GetString(Bytes);
  end;
  Result := ParseLrc(Text);
end;

function LrcLineAt(const Lyrics: TLrcLyrics; TimeMs: Int64): Integer;
begin
  Result := -1;
  var Lo := 0; var Hi := High(Lyrics);
  while Lo <= Hi do
  begin
    var Mid := (Lo + Hi) div 2;
    if Lyrics[Mid].TimeMs <= TimeMs then begin Result := Mid; Lo := Mid + 1; end
    else Hi := Mid - 1;
  end;
end;

function FindLrcFor(const MediaPath: string): string;
begin
  Result := '';
  if (MediaPath = '') or MediaPath.Contains('://') then Exit;
  var Base := ChangeFileExt(ExtractFileName(MediaPath), '.lrc');
  for var C in [TPath.Combine(ExtractFilePath(MediaPath), Base),
                TPath.Combine(TPath.Combine(ExtractFilePath(MediaPath), 'Lyrics'), Base)] do
    if TFile.Exists(C) then Exit(C);
end;

end.
