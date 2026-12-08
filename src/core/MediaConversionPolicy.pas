unit MediaConversionPolicy;

interface

uses System.SysUtils;

const
  ConvertMP4 = 0;
  ConvertWebM = 1;
  ConvertMP3 = 2;
  ConvertFLAC = 3;
  ConvertLight1080 = 4;
  ConvertLight720 = 5;
  ConvertLight480 = 6;
  ConvertRemuxMP4 = 7;
  ConvertRemuxMKV = 8;
  ConvertRemuxTS = 9;
  ConvertHDRSDR1080 = 10;
  ConvertHDRSDR720 = 11;
  ConvertHDRSDR2160 = 12;
  ConversionProfileCount = 13;

type
  TConversionProfile = record
    Name, Extension, Mux, Transcode: string;
    MaxWidth, MaxHeight: Cardinal;
    AudioOnly, Remux, HDRToneMap: Boolean;
  end;

function ConversionProfile(Index: Integer; out Profile: TConversionProfile): Boolean;
function IsSafeConversionPath(const Filename: string): Boolean;
function BuildConversionPipeline(Index: Integer; const StagingPath: string;
  out Pipeline, Error: string): Boolean;
function IsSafeConversionOption(const Option: string): Boolean;

implementation

uses System.StrUtils, System.Math;

function ConversionProfile(Index: Integer; out Profile: TConversionProfile): Boolean;
const X264 = 'vcodec=h264,venc=x264{preset=veryfast,crf=22,lookahead=0,bframes=0},threads=2,acodec=mp4a,ab=160,channels=2';
begin
  Profile := Default(TConversionProfile);
  Result := (Index >= 0) and (Index < ConversionProfileCount);
  if not Result then Exit;
  Profile.Extension := '.mp4'; Profile.Mux := 'mp4';
  case Index of
    ConvertMP4:
      begin Profile.Name := 'Video - H.264 + AAC (MP4, quality based)'; Profile.Transcode := X264; end;
    ConvertWebM:
      begin
        Profile.Name := 'Video - VP8 + Vorbis (WebM)';
        Profile.Extension := '.webm'; Profile.Mux := 'avformat{mux=webm}';
        Profile.Transcode := 'vcodec=VP80,venc=vpx{quality-mode=1},threads=2,acodec=vorb,ab=128,channels=2';
      end;
    ConvertMP3:
      begin
        Profile.Name := 'Audio - MP3'; Profile.Extension := '.mp3'; Profile.Mux := 'raw';
        Profile.Transcode := 'vcodec=none,acodec=mp3,ab=192,channels=2'; Profile.AudioOnly := True;
      end;
    ConvertFLAC:
      begin
        Profile.Name := 'Audio - FLAC'; Profile.Extension := '.flac'; Profile.Mux := 'raw';
        Profile.Transcode := 'vcodec=none,acodec=flac'; Profile.AudioOnly := True;
      end;
    ConvertLight1080, ConvertLight720, ConvertLight480:
      begin
        case Index of
          ConvertLight1080: begin Profile.MaxWidth := 1920; Profile.MaxHeight := 1080; end;
          ConvertLight720: begin Profile.MaxWidth := 1280; Profile.MaxHeight := 720; end;
          ConvertLight480: begin Profile.MaxWidth := 854; Profile.MaxHeight := 480; end;
        end;
        Profile.Name := Format('Lighter copy - up to %dp H.264 / AAC', [Profile.MaxHeight]);
        // VLC's maximum dimensions fit the source, retaining aspect without
        // upscaling. No fixed width/height, and no forced source frame rate.
        Profile.Transcode := X264 + Format(',maxwidth=%d,maxheight=%d', [Profile.MaxWidth, Profile.MaxHeight]);
      end;
    ConvertRemuxMP4:
      begin Profile.Name := 'Remux - MP4 (copy supported tracks)'; Profile.Remux := True; end;
    ConvertRemuxMKV:
      begin
        Profile.Name := 'Remux - Matroska (copy supported tracks)';
        Profile.Extension := '.mkv'; Profile.Mux := 'avformat{mux=matroska}'; Profile.Remux := True;
      end;
    ConvertHDRSDR1080, ConvertHDRSDR720, ConvertHDRSDR2160:
      begin
        Profile.HDRToneMap := True;
        case Index of
          ConvertHDRSDR720: Profile.MaxHeight := 720;
          ConvertHDRSDR2160: Profile.MaxHeight := 2160;
        else Profile.MaxHeight := 1080;
        end;
        Profile.Name := Format('HDR to SDR - up to %dp H.264 / AAC (verified media tools)', [Profile.MaxHeight]);
      end;
    ConvertRemuxTS:
      begin
        Profile.Name := 'Remux - MPEG-TS (copy supported tracks)';
        Profile.Extension := '.ts'; Profile.Mux := 'ts'; Profile.Remux := True;
      end;
  end;
end;

function IsSafeConversionPath(const Filename: string): Boolean;
var I: Integer;
begin
  Result := False;
  if (Filename = '') or (Length(Filename) > 240) or (Pos('://', Filename) <> 0) or
     StartsText('\\?\', Filename) or StartsText('\\.\', Filename) then Exit;
  for I := 1 to Length(Filename) do
  begin
    if (Filename[I] < #32) or (Filename[I] = #127) or
       CharInSet(Filename[I], ['"', '''', '{', '}', ';', ',', '<', '>', '|', '*', '?']) then Exit;
    if (Filename[I] = ':') and (I <> 2) then Exit; // reject alternate data streams
  end;
  Result := True;
end;

function BuildConversionPipeline(Index: Integer; const StagingPath: string;
  out Pipeline, Error: string): Boolean;
var Profile: TConversionProfile;
begin
  Pipeline := ''; Error := ''; Result := False;
  if not ConversionProfile(Index, Profile) then
  begin Error := 'Choose a conversion profile'; Exit; end;
  if Profile.HDRToneMap then
  begin Error := 'HDR conversion requires the verified floating-point media-tool pipeline'; Exit; end;
  if not IsSafeConversionPath(StagingPath) then
  begin Error := 'The destination path contains unsupported stream-output characters'; Exit; end;
  Pipeline := ':sout=#';
  if Profile.Transcode <> '' then Pipeline := Pipeline + 'transcode{' + Profile.Transcode + '}:';
  Pipeline := Pipeline + 'std{access=file,mux=' + Profile.Mux + ',dst="' + StagingPath.Replace('\', '/') + '"}';
  Result := True;
end;

function IsSafeConversionOption(const Option: string): Boolean;
var Value: string; Number: Double;
begin
  Result := False;
  if (Length(Option) > 4096) or (Option = '') then Exit;
  for var C in Option do if (C < #32) or (C = #127) then Exit;
  if StartsText(':http-user-agent=', Option) then
    Exit(Length(Option) > Length(':http-user-agent='));
  if StartsText(':http-referrer=', Option) then
  begin
    Value := Copy(Option, Length(':http-referrer=') + 1, MaxInt);
    Exit(StartsText('https://', Value) or StartsText('http://', Value));
  end;
  if StartsText(':start-time=', Option) or StartsText(':stop-time=', Option) then
  begin
    Value := Copy(Option, Pos('=', Option) + 1, MaxInt);
    Result := TryStrToFloat(Value, Number, TFormatSettings.Invariant) and
      not IsNan(Number) and not IsInfinite(Number) and (Number >= 0) and (Number <= 48 * 3600);
  end;
end;

end.
