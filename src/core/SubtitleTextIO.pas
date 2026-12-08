unit SubtitleTextIO;

interface

uses System.SysUtils;

type
  TSubtitleCue = record
    StartMS, EndMS: Int64;
    Text: string;
  end;

function ReadSubtitleText(const Path: string; MaximumBytes: Integer): string;
function DecodeSubtitleText(const Bytes: TBytes): string;
function ParseSubtitleTimestamp(const Value: string; out Milliseconds: Int64): Boolean;
function ParseSRTCues(const Text: string; MaximumCues: Integer = 50000): TArray<TSubtitleCue>;
function ParseWebVTTCues(const Text: string; MaximumCues: Integer = 50000): TArray<TSubtitleCue>;
function SRTCuesText(const Cues: TArray<TSubtitleCue>): string;
function SameSubtitleFile(const A, B: string): Boolean;
procedure WriteSubtitleAtomic(const Path, Text: string; MaximumBytes: Integer = 16 * 1024 * 1024);

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.Math, System.Generics.Collections,
  System.RegularExpressions, System.NetEncoding;

function DecodeSubtitleText(const Bytes: TBytes): string;
var Offset, Size, Needed, I: Integer; BigEndian: Boolean; Code: Word;
begin
  Result := ''; Size := Length(Bytes); Offset := 0;
  if Size = 0 then Exit;
  if (Size >= 4) and
    (((Bytes[0] = 0) and (Bytes[1] = 0) and (Bytes[2] = $FE) and (Bytes[3] = $FF)) or
     ((Bytes[0] = $FF) and (Bytes[1] = $FE) and (Bytes[2] = 0) and (Bytes[3] = 0))) then
    raise EConvertError.Create('UTF-32 subtitles must be converted to UTF-8 first.');
  if (Size >= 2) and (((Bytes[0] = $FF) and (Bytes[1] = $FE)) or
    ((Bytes[0] = $FE) and (Bytes[1] = $FF))) then
  begin
    if Odd(Size - 2) then raise EConvertError.Create('Truncated UTF-16 subtitle.');
    BigEndian := Bytes[0] = $FE; SetLength(Result, (Size - 2) div 2);
    for I := 1 to Length(Result) do
    begin
      Offset := I * 2;
      if BigEndian then Code := (Word(Bytes[Offset]) shl 8) or Bytes[Offset + 1]
      else Code := Bytes[Offset] or (Word(Bytes[Offset + 1]) shl 8);
      Result[I] := Char(Code);
    end;
    I := 1;
    while I <= Length(Result) do
    begin
      Code := Ord(Result[I]);
      if (Code >= $D800) and (Code <= $DBFF) then
      begin
        Inc(I);
        if (I > Length(Result)) or (Ord(Result[I]) < $DC00) or (Ord(Result[I]) > $DFFF) then
          raise EConvertError.Create('Invalid UTF-16 subtitle surrogate.');
      end
      else if (Code >= $DC00) and (Code <= $DFFF) then
        raise EConvertError.Create('Invalid UTF-16 subtitle surrogate.');
      Inc(I);
    end;
  end
  else
  begin
    if (Size >= 3) and (Bytes[0] = $EF) and (Bytes[1] = $BB) and (Bytes[2] = $BF) then Offset := 3;
    if Size = Offset then Exit;
    Needed := MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, PAnsiChar(@Bytes[Offset]), Size - Offset, nil, 0);
    if Needed = 0 then raise EConvertError.Create('Subtitle encoding is not valid UTF-8; save it as UTF-8 or UTF-16 with a BOM.');
    SetLength(Result, Needed);
    if MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, PAnsiChar(@Bytes[Offset]), Size - Offset,
      PChar(Result), Needed) <> Needed then raise EConvertError.Create('Could not decode subtitle text.');
  end;
  if Result.Contains(#0) then raise EConvertError.Create('Subtitle text contains a binary NUL.');
end;

function ReadSubtitleText(const Path: string; MaximumBytes: Integer): string;
var Stream: TFileStream; Bytes: TBytes;
begin
  if (MaximumBytes <= 0) or (MaximumBytes > 16 * 1024 * 1024) then
    raise EArgumentOutOfRangeException.Create('Invalid subtitle input bound.');
  Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
  try
    if (Stream.Size <= 0) or (Stream.Size > MaximumBytes) then
      raise EReadError.Create('Subtitle input is empty or exceeds its size limit.');
    SetLength(Bytes, Integer(Stream.Size)); Stream.ReadBuffer(Bytes[0], Length(Bytes));
    Result := DecodeSubtitleText(Bytes);
  finally Stream.Free; end;
end;

function ParseSubtitleTimestamp(const Value: string; out Milliseconds: Int64): Boolean;
var H, M, S, MS: Integer; Parts: TArray<string>; Input: string;
begin
  Result := False; Milliseconds := 0;
  Input := Trim(Value);
  // An SRT timing line may have positional settings after the end timestamp.
  var Space := Pos(' ', Input); if Space > 0 then Input := Copy(Input, 1, Space - 1);
  Parts := Input.Replace(',', ':').Replace('.', ':').Split([':']);
  if (Length(Parts) <> 4) or (Length(Parts[3]) <> 3) then Exit;
  for var Part in Parts do
  begin
    if Part = '' then Exit;
    for var C in Part do if not CharInSet(C, ['0'..'9']) then Exit;
  end;
  if not TryStrToInt(Parts[0], H) or not TryStrToInt(Parts[1], M) or
    not TryStrToInt(Parts[2], S) or not TryStrToInt(Parts[3], MS) then Exit;
  if (H < 0) or (H > 999) or (M < 0) or (M > 59) or (S < 0) or (S > 59) or (MS < 0) or (MS > 999) then Exit;
  Milliseconds := ((Int64(H) * 60 + M) * 60 + S) * 1000 + MS; Result := True;
end;

function ParseSRTCues(const Text: string; MaximumCues: Integer): TArray<TSubtitleCue>;
var Lines: TStringList; Cues: TList<TSubtitleCue>; I, Separator: Integer;
  Cue: TSubtitleCue;
begin
  Result := nil;
  if (MaximumCues < 1) or (MaximumCues > 50000) or (Length(Text) > 8 * 1024 * 1024) then
    raise EArgumentOutOfRangeException.Create('Subtitle document exceeds its limit.');
  Lines := TStringList.Create; Cues := TList<TSubtitleCue>.Create;
  try
    Lines.Text := Text; I := 0;
    if Lines.Count > 250000 then raise EReadError.Create('Subtitle line limit exceeded.');
    while I < Lines.Count do
    begin
      Separator := Pos('-->', Lines[I]); Cue := Default(TSubtitleCue);
      if (Separator = 0) or not ParseSubtitleTimestamp(Copy(Lines[I], 1, Separator - 1), Cue.StartMS) or
        not ParseSubtitleTimestamp(Copy(Lines[I], Separator + 3, MaxInt), Cue.EndMS) or
        (Cue.EndMS <= Cue.StartMS) then begin Inc(I); Continue; end;
      Inc(I);
      while (I < Lines.Count) and (Trim(Lines[I]) <> '') do
      begin
        if Cue.Text <> '' then Cue.Text := Cue.Text + #10;
        Cue.Text := Cue.Text + Lines[I];
        if Length(Cue.Text) > 32768 then raise EReadError.Create('Subtitle cue is too large.');
        Inc(I);
      end;
      if Cue.Text <> '' then
      begin
        if Cues.Count >= MaximumCues then raise EReadError.Create('Subtitle cue limit exceeded.');
        Cues.Add(Cue);
      end;
    end;
    Result := Cues.ToArray;
  finally Lines.Free; Cues.Free; end;
end;

function WebVTTTimestamp(const Value: string; out MS: Int64): Boolean;
var Token: string;
begin
  Token := Trim(Value).Replace(#9, ' ');
  var Space := Pos(' ', Token); if Space > 0 then Token := Copy(Token, 1, Space - 1);
  Result := TRegEx.IsMatch(Token, '^(?:[0-9]{2,3}:)?[0-9]{2}:[0-9]{2}\.[0-9]{3}$');
  MS := 0; if not Result then Exit;
  if Length(Token.Split([':'])) = 2 then Token := '00:' + Token;
  Result := ParseSubtitleTimestamp(Token, MS);
end;

function ParseWebVTTCues(const Text: string; MaximumCues: Integer): TArray<TSubtitleCue>;
var Lines: TStringList; Cues: TList<TSubtitleCue>; I, Separator: Integer; Cue: TSubtitleCue;
begin
  Result := nil;
  if (MaximumCues < 1) or (MaximumCues > 50000) or (Length(Text) > 8 * 1024 * 1024) then
    raise EArgumentOutOfRangeException.Create('Subtitle document exceeds its limit.');
  Lines := TStringList.Create; Cues := TList<TSubtitleCue>.Create;
  try
    Lines.Text := Text;
    if (Lines.Count = 0) or not TRegEx.IsMatch(Lines[0], '^WEBVTT(?:[ \t].*)?$') then
      raise EConvertError.Create('The caption does not have a WebVTT signature.');
    if Lines.Count > 250000 then raise EReadError.Create('Subtitle line limit exceeded.');
    I := 1;
    while (I < Lines.Count) and (Trim(Lines[I]) <> '') do
    begin
      // A segmented HLS timeline needs an adapter with the current media clock.
      // Treating it as a standalone subtitle would silently misalign the cues.
      if Lines[I].StartsWith('X-TIMESTAMP-MAP', True) then
        raise EConvertError.Create('Segmented WebVTT needs a stream timeline and cannot be attached as a standalone subtitle.');
      Inc(I);
    end;
    while I < Lines.Count do
    begin
      var Line := Trim(Lines[I]);
      if (Line = 'NOTE') or Line.StartsWith('NOTE ') or Line.StartsWith('NOTE'#9) or
        (Line = 'STYLE') or (Line = 'REGION') then
      begin
        repeat Inc(I); until (I >= Lines.Count) or (Trim(Lines[I]) = '');
        Continue;
      end;
      Separator := Pos('-->', Line); Cue := Default(TSubtitleCue);
      if (Separator = 0) or not WebVTTTimestamp(Copy(Line, 1, Separator - 1), Cue.StartMS) or
        not WebVTTTimestamp(Copy(Line, Separator + 3, MaxInt), Cue.EndMS) or
        (Cue.EndMS <= Cue.StartMS) then begin Inc(I); Continue; end;
      Inc(I);
      while (I < Lines.Count) and (Trim(Lines[I]) <> '') do
      begin
        if Cue.Text <> '' then Cue.Text := Cue.Text + #10;
        Cue.Text := Cue.Text + Lines[I];
        if Length(Cue.Text) > 32768 then raise EReadError.Create('Subtitle cue is too large.');
        Inc(I);
      end;
      // Standalone SRT retains text and cue timing. WebVTT-only CSS, voice tags
      // and inline karaoke timestamps are intentionally flattened to plain text.
      Cue.Text := TRegEx.Replace(Cue.Text, '<[^>]{0,1024}>', '');
      Cue.Text := TNetEncoding.HTML.Decode(Cue.Text);
      if Cue.Text <> '' then
      begin
        if Cues.Count >= MaximumCues then raise EReadError.Create('Subtitle cue limit exceeded.');
        Cues.Add(Cue);
      end;
    end;
    Result := Cues.ToArray;
  finally Lines.Free; Cues.Free; end;
end;

function SRTTime(Value: Int64): string;
begin
  Result := Format('%.2d:%.2d:%.2d,%.3d', [Value div 3600000, (Value div 60000) mod 60,
    (Value div 1000) mod 60, Value mod 1000]);
end;

function SRTCuesText(const Cues: TArray<TSubtitleCue>): string;
var Output: TStringBuilder;
begin
  Output := TStringBuilder.Create;
  try
    for var I := 0 to High(Cues) do
    begin
      if (Cues[I].StartMS < 0) or (Cues[I].EndMS <= Cues[I].StartMS) or
        (Cues[I].EndMS > 3600000000) then raise EConvertError.Create('Invalid subtitle cue timing.');
      Output.Append(IntToStr(I + 1)).Append(#13#10);
      Output.Append(SRTTime(Cues[I].StartMS)).Append(' --> ').Append(SRTTime(Cues[I].EndMS)).Append(#13#10);
      Output.Append(Cues[I].Text.Replace(#13#10, #10).Replace(#13, #10).Replace(#10, #13#10)).Append(#13#10#13#10);
      if Output.Length > 8 * 1024 * 1024 then raise EReadError.Create('Subtitle output is too large.');
    end;
    Result := Output.ToString;
  finally Output.Free; end;
end;

function SameSubtitleFile(const A, B: string): Boolean;
var Left, Right: THandle; L, R: TByHandleFileInformation;
begin
  Result := SameText(TPath.GetFullPath(A), TPath.GetFullPath(B));
  if Result or not FileExists(A) or not FileExists(B) then Exit;
  Left := CreateFile(PChar(A), 0, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if Left = INVALID_HANDLE_VALUE then Exit;
  try
    Right := CreateFile(PChar(B), 0, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
      nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
    if Right = INVALID_HANDLE_VALUE then Exit;
    try
      if GetFileInformationByHandle(Left, L) and GetFileInformationByHandle(Right, R) then
        Result := (L.dwVolumeSerialNumber = R.dwVolumeSerialNumber) and
          (L.nFileIndexHigh = R.nFileIndexHigh) and (L.nFileIndexLow = R.nFileIndexLow);
    finally CloseHandle(Right); end;
  finally CloseHandle(Left); end;
end;

procedure WriteSubtitleAtomic(const Path, Text: string; MaximumBytes: Integer);
var Temporary, Folder: string; Bytes: TBytes; Stream: TFileStream;
begin
  if (MaximumBytes < 1) or (MaximumBytes > 16 * 1024 * 1024) or
    (Length(Text) > MaximumBytes) then raise EReadError.Create('Subtitle output exceeds its size limit.');
  Bytes := TEncoding.UTF8.GetBytes(Text);
  if Length(Bytes) > MaximumBytes then raise EReadError.Create('Subtitle output exceeds its size limit.');
  Folder := TPath.GetDirectoryName(TPath.GetFullPath(Path)); TDirectory.CreateDirectory(Folder);
  Temporary := TPath.Combine(Folder, '.vlc-subtitle-' + TGUID.NewGuid.ToString + '.tmp');
  try
    Stream := TFileStream.Create(Temporary, fmCreate or fmShareExclusive);
    try
      if Length(Bytes) > 0 then Stream.WriteBuffer(Bytes[0], Length(Bytes));
      if not FlushFileBuffers(Stream.Handle) then RaiseLastOSError;
    finally Stream.Free; end;
    if not MoveFileEx(PChar(Temporary), PChar(TPath.GetFullPath(Path)),
      MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    Temporary := '';
  finally if Temporary <> '' then System.SysUtils.DeleteFile(Temporary); end;
end;

end.
