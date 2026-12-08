unit DualSubtitles;

interface

// Historical name retained: output is ASS with independent top/bottom styles.
// Offsets move each input's cues; they never alter the original subtitle files.
function BuildDualSRT(const Primary, Secondary, Destination, FontName: string;
  PrimaryOffsetMS: Int64 = 0; SecondaryOffsetMS: Int64 = 0): Boolean;

implementation

uses System.SysUtils, System.Classes, System.IOUtils, System.RegularExpressions,
  System.Math, SubtitleTextIO;

function ASSTime(Value: Int64): string;
begin
  Result := Format('%d:%.2d:%.2d.%.2d',
    [Value div 3600000, (Value div 60000) mod 60, (Value div 1000) mod 60, (Value div 10) mod 100]);
end;

function BuildDualSRT(const Primary, Secondary, Destination, FontName: string;
  PrimaryOffsetMS, SecondaryOffsetMS: Int64): Boolean;
var Output: TStringList; TotalCharacters: Integer;
  function AppendSRT(const Path, Style: string; OffsetMS: Int64): Integer;
  begin
    Result := 0;
    var Cues := ParseSRTCues(ReadSubtitleText(Path, 4 * 1024 * 1024), 50000);
    for var Cue in Cues do
    begin
      var StartTime := Max(Int64(0), Cue.StartMS + OffsetMS);
      var EndTime := Cue.EndMS + OffsetMS;
      if EndTime <= StartTime then Continue;
      // Remove only supported SRT styling. Untrusted text cannot emit ASS
      // drawing/override commands or introduce an extra Dialogue record.
      var Text := TRegEx.Replace(Cue.Text, '</?(?:b|i|u|font)(?:\s[^>]*)?>', '', [roIgnoreCase]);
      Text := Text.Replace('\', #$FF3C).Replace('{', #$FF5B).Replace('}', #$FF5D);
      Text := Text.Replace(#13#10, #10).Replace(#13, #10).Replace(#10, '\N');
      for var I := 1 to Length(Text) do if (Text[I] < ' ') then Text[I] := ' ';
      if Text = '' then Continue;
      var Line := 'Dialogue: 0,' + ASSTime(StartTime) + ',' + ASSTime(EndTime) + ',' + Style + ',,0,0,0,,' + Text;
      Inc(TotalCharacters, Length(Line));
      if TotalCharacters > 8 * 1024 * 1024 then raise EReadError.Create('Dual subtitle output limit exceeded.');
      Output.Add(Line); Inc(Result);
    end;
  end;
begin
  Result := False;
  if not FileExists(Primary) or not FileExists(Secondary) then Exit;
  if SameSubtitleFile(Primary, Destination) or SameSubtitleFile(Secondary, Destination) then
    raise EArgumentException.Create('Dual subtitles must be saved separately from both original files.');
  if (PrimaryOffsetMS < -600000) or (PrimaryOffsetMS > 600000) or
    (SecondaryOffsetMS < -600000) or (SecondaryOffsetMS > 600000) then
    raise EArgumentOutOfRangeException.Create('Subtitle offsets must be within ten minutes.');
  Output := TStringList.Create; TotalCharacters := 0;
  try
    Output.Add('[Script Info]'); Output.Add('ScriptType: v4.00+');
    Output.Add('PlayResX: 1920'); Output.Add('PlayResY: 1080'); Output.Add('WrapStyle: 0');
    Output.Add('[V4+ Styles]');
    Output.Add('Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding');
    var Font := Copy(FontName.Replace(',', ' ').Replace('{', ' ').Replace('}', ' '), 1, 128);
    for var I := 1 to Length(Font) do if Font[I] < ' ' then Font[I] := ' ';
    Font := Trim(Font); if Font = '' then Font := 'Segoe UI';
    Output.Add('Style: Primary,' + Font + ',44,&H00FFFFFF,&H00FFFFFF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,48,48,48,1');
    Output.Add('Style: Secondary,' + Font + ',44,&H00FFFFFF,&H00FFFFFF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,8,48,48,48,1');
    Output.Add('[Events]');
    Output.Add('Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text');
    if (AppendSRT(Primary, 'Primary', PrimaryOffsetMS) = 0) or
      (AppendSRT(Secondary, 'Secondary', SecondaryOffsetMS) = 0) then Exit;
    WriteSubtitleAtomic(Destination, Output.Text); Result := True;
  finally Output.Free; end;
end;

end.
