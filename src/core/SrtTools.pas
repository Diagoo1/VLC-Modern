unit SrtTools;

// Small SubRip (.srt) toolkit for the subtitle tools: cue list, timing shift,
// frame-rate conversion and saving. Pure Delphi RTL; no UI.

interface

uses System.SysUtils, System.Classes;

type
  TSrtCue = record
    StartMs, EndMs: Int64;
    Text: string;
  end;
  TSrtCues = TArray<TSrtCue>;

function LoadSrtFile(const Path: string): TSrtCues;
procedure SaveSrtFile(const Path: string; const Cues: TSrtCues);
function ShiftSrtCues(const Cues: TSrtCues; DeltaMs: Int64): TSrtCues;
// Factor = source fps / target fps (e.g. 23.976 -> 25: 23.976/25).
function ScaleSrtCues(const Cues: TSrtCues; Factor: Double): TSrtCues;
function SrtCueAt(const Cues: TSrtCues; TimeMs: Int64): Integer;
function SrtTimeText(Ms: Int64; Fraction: Boolean = True): string;
function SrtPlainText(const Text: string): string;

implementation

uses System.StrUtils, System.Math, System.IOUtils;

const MaxSrtBytes = 32 * 1024 * 1024;

function DecodeSubtitleBytes(const Bytes: TBytes): string;
var Encoding: TEncoding;
begin
  Encoding := nil;
  var Offset := TEncoding.GetBufferEncoding(Bytes, Encoding);
  if (Offset = 0) and (Encoding = TEncoding.Default) then
  begin
    // No BOM: prefer UTF-8 when the bytes are valid UTF-8, else the ANSI code page.
    try
      Result := TEncoding.UTF8.GetString(Bytes);
      if TEncoding.UTF8.GetByteCount(Result) = Length(Bytes) then Exit;
    except
    end;
    Exit(TEncoding.ANSI.GetString(Bytes));
  end;
  Result := Encoding.GetString(Bytes, Offset, Length(Bytes) - Offset);
end;

function ParseTime(const S: string; out Ms: Int64): Boolean;
var Parts: TArray<string>; H, M, Sec, Frac: Integer; FracText: string;
begin
  Result := False;
  var T := Trim(S).Replace('.', ',');
  var Comma := Pos(',', T);
  if Comma > 0 then begin FracText := Copy(T, Comma + 1, 3); T := Copy(T, 1, Comma - 1); end
  else FracText := '0';
  Parts := T.Split([':']);
  if Length(Parts) <> 3 then Exit;
  if not (TryStrToInt(Parts[0], H) and TryStrToInt(Parts[1], M) and TryStrToInt(Parts[2], Sec)) then Exit;
  while Length(FracText) < 3 do FracText := FracText + '0';
  if not TryStrToInt(FracText, Frac) then Exit;
  Ms := ((Int64(H) * 60 + M) * 60 + Sec) * 1000 + Frac;
  Result := True;
end;

function LoadSrtFile(const Path: string): TSrtCues;
var Stream: TFileStream; Bytes: TBytes; Lines: TStringList;
begin
  Result := nil;
  Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    if Stream.Size > MaxSrtBytes then raise EInOutError.Create('Subtitle file is too large');
    SetLength(Bytes, Stream.Size);
    if Length(Bytes) > 0 then Stream.ReadBuffer(Bytes[0], Length(Bytes));
  finally Stream.Free; end;
  Lines := TStringList.Create;
  try
    Lines.Text := DecodeSubtitleBytes(Bytes);
    var I := 0;
    while I < Lines.Count do
    begin
      var Line := Lines[I];
      var Arrow := Pos('-->', Line);
      if Arrow > 0 then
      begin
        var Cue: TSrtCue;
        var EndText := Trim(Copy(Line, Arrow + 3, MaxInt));
        var Space := Pos(' ', EndText); // drop "X1:.. Y1:.." position hints
        if Space > 0 then EndText := Copy(EndText, 1, Space - 1);
        if ParseTime(Copy(Line, 1, Arrow - 1), Cue.StartMs) and ParseTime(EndText, Cue.EndMs) then
        begin
          var Text := '';
          Inc(I);
          while (I < Lines.Count) and (Trim(Lines[I]) <> '') do
          begin
            if Text <> '' then Text := Text + sLineBreak;
            Text := Text + Lines[I];
            Inc(I);
          end;
          Cue.Text := Text;
          Result := Result + [Cue];
          Continue;
        end;
      end;
      Inc(I);
    end;
  finally Lines.Free; end;
end;

function SrtTimeText(Ms: Int64; Fraction: Boolean): string;
begin
  if Ms < 0 then Ms := 0;
  var H := Ms div 3600000; var M := (Ms div 60000) mod 60; var S := (Ms div 1000) mod 60;
  if Fraction then Result := Format('%.2d:%.2d:%.2d,%.3d', [H, M, S, Ms mod 1000])
  else Result := Format('%.2d:%.2d:%.2d', [H, M, S]);
end;

procedure SaveSrtFile(const Path: string; const Cues: TSrtCues);
var Builder: TStringBuilder;
begin
  Builder := TStringBuilder.Create;
  try
    for var I := 0 to High(Cues) do
    begin
      Builder.Append(IntToStr(I + 1)).Append(sLineBreak);
      Builder.Append(SrtTimeText(Cues[I].StartMs)).Append(' --> ').Append(SrtTimeText(Cues[I].EndMs)).Append(sLineBreak);
      Builder.Append(Cues[I].Text).Append(sLineBreak).Append(sLineBreak);
    end;
    var Temp := Path + '.tmp';
    TFile.WriteAllText(Temp, Builder.ToString, TEncoding.UTF8); // UTF-8 with BOM
    if FileExists(Path) and not DeleteFile(Path) then
    begin DeleteFile(Temp); RaiseLastOSError; end;
    if not RenameFile(Temp, Path) then RaiseLastOSError;
  finally Builder.Free; end;
end;

function ShiftSrtCues(const Cues: TSrtCues; DeltaMs: Int64): TSrtCues;
begin
  Result := nil;
  for var Cue in Cues do
  begin
    var C := Cue;
    C.StartMs := C.StartMs + DeltaMs; C.EndMs := C.EndMs + DeltaMs;
    if C.EndMs <= 0 then Continue; // shifted before the start: dropped
    if C.StartMs < 0 then C.StartMs := 0;
    Result := Result + [C];
  end;
end;

function ScaleSrtCues(const Cues: TSrtCues; Factor: Double): TSrtCues;
begin
  Result := Copy(Cues);
  for var I := 0 to High(Result) do
  begin
    Result[I].StartMs := Round(Result[I].StartMs * Factor);
    Result[I].EndMs := Round(Result[I].EndMs * Factor);
  end;
end;

function SrtCueAt(const Cues: TSrtCues; TimeMs: Int64): Integer;
begin
  Result := -1;
  for var I := 0 to High(Cues) do
    if (TimeMs >= Cues[I].StartMs) and (TimeMs <= Cues[I].EndMs) then Exit(I);
end;

function SrtPlainText(const Text: string): string;
begin
  // Strip simple tags (<i>, <font ...>, {\an8}) for clipboard/list display.
  Result := '';
  var Depth := 0; var Brace := 0;
  for var Ch in Text do
    case Ch of
      '<': Inc(Depth);
      '>': if Depth > 0 then Dec(Depth) else Result := Result + Ch;
      '{': Inc(Brace);
      '}': if Brace > 0 then Dec(Brace) else Result := Result + Ch;
    else
      if (Depth = 0) and (Brace = 0) then Result := Result + Ch;
    end;
  Result := Trim(Result);
end;

end.
