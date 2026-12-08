unit MediaIdentity;

interface

uses System.SysUtils;

type
  TMediaName = record
    Title: string;
    Year, Season, Episode: Integer;
    IsEpisode: Boolean;
  end;

function ParseMediaName(const FileName: string): TMediaName;
function NormalizedMediaPath(const Path: string): string;
function MediaFileKey(const Path: string; Size, Modified: Int64): string;
// Conservative name-only classification for UI callers. Unknown/remote device
// mappings must be opened/probed by a worker, never by a VCL FileExists call.
function MediaPathNeedsBackgroundIO(const Path: string): Boolean;
function ReadMediaFileIdentity(const Path: string; out Key: string;
  out Size, Modified: Int64): Boolean;
function IsLocalMediaExtension(const Extension: string): Boolean;
function FindNextLocalEpisode(const Current: string; const Cancelled: TFunc<Boolean>): string;
function FindMatchingExternalAudio(const Current: string; const PreferredLanguage: string;
  const Cancelled: TFunc<Boolean>): TArray<string>;

implementation

uses Winapi.Windows, System.Classes, System.StrUtils, System.RegularExpressions,
  System.IOUtils, System.Hash, System.Generics.Collections, System.DateUtils;

function ParseMediaName(const FileName: string): TMediaName;
begin
  Result := Default(TMediaName);
  var Name := TPath.GetFileNameWithoutExtension(FileName);
  if Length(Name)>1024 then Name:=Copy(Name,1,1024);
  var Episode := TRegEx.Match(Name,'(?i)(?:^|[ ._\-])s([0-9]{1,3})e([0-9]{1,4})(?:[^0-9]|$)');
  if not Episode.Success then Episode:=TRegEx.Match(Name,'(?i)(?:^|[ ._\-])([0-9]{1,3})x([0-9]{1,4})(?:[^0-9]|$)');
  if Episode.Success then
  begin
    Result.Season:=StrToIntDef(Episode.Groups[1].Value,0);
    Result.Episode:=StrToIntDef(Episode.Groups[2].Value,0);
    Result.IsEpisode:=Result.Episode>0;
    Name:=Copy(Name,1,Episode.Index - 1);
  end
  else
  begin
    Episode := TRegEx.Match(Name, '(?i)(?:episode|الحلقة|حلقة)[ ._\-]*([0-9]{1,4})(?![0-9])');
    if Episode.Success then
    begin
      var Season := TRegEx.Match(Name, '(?i)(?:season|الموسم)[ ._\-]*([0-9]{1,3})(?![0-9])');
      Result.Season := 1;
      if Season.Success then Result.Season := StrToIntDef(Season.Groups[1].Value, 0);
      Result.Episode := StrToIntDef(Episode.Groups[1].Value, 0);
      Result.IsEpisode := Result.Episode > 0;
      Name := Copy(Name, 1, Episode.Index - 1);
      Name := TRegEx.Replace(Name, '(?i)(?:season|الموسم)[ ._\-]*[0-9]{1,3}', '');
      Name := TRegEx.Replace(Name, '^مسلسل\s+', '');
    end;
  end;
  var YearIndex := -1;
  // A title may itself be a year (1917, 2012) or contain one (Blade Runner
  // 2049). Require a real prefix and prefer the last plausible release year.
  for var Year in TRegEx.Matches(Name, '(?:^|[ ._(\-\[])((?:19|20)[0-9]{2})(?=[ ._)\-\]]|$)') do
  begin
    var Number := StrToIntDef(Year.Groups[1].Value, 0);
    if (Number > YearOf(Date) + 1) or
      not TRegEx.IsMatch(Copy(Name, 1, Year.Index - 1), '[\p{L}\p{N}]') then Continue;
    Result.Year := Number; YearIndex := Year.Index;
  end;
  if YearIndex >= 0 then Name := Copy(Name, 1, YearIndex);
  Name:=TRegEx.Replace(Name,'(?i)(?:[ ._\-])(?:2160p|1080p|720p|480p|4k|uhd|bluray|bdrip|webrip|web-dl|hdtv|x264|x265|h264|h265|hevc|av1)(?:[ ._\-].*)?$','');
  Name:=TRegEx.Replace(Name,'[._]+',' ');
  Result.Title:=Trim(TRegEx.Replace(Name,'\s+',' '));
end;

function NextMediaEntry(var Search: TSearchRec; out ErrorCode: Integer): Boolean;
begin
  ErrorCode := FindNext(Search);
  Result := ErrorCode = 0;
end;

function NormalizedMediaPath(const Path: string): string;
begin
  Result := LowerCase(TPath.GetFullPath(Path));
  // C:\ and a UNC share root must retain their root separator. Turning C:\
  // into C: changes it into a path relative to that drive's current directory.
  while (Length(Result) > Length(TPath.GetPathRoot(Result))) and
    CharInSet(Result[Length(Result)], ['\', '/']) do Delete(Result, Length(Result), 1);
end;

function MediaFileKey(const Path: string; Size, Modified: Int64): string;
begin
  Result := THashSHA2.GetHashString(NormalizedMediaPath(Path)+#0+
    IntToStr(Size)+#0+IntToStr(Modified));
end;

function MediaPathNeedsBackgroundIO(const Path: string): Boolean;
var Device: array[0..4095] of Char; Name, Drive, Target: string;
begin
  Result := True;
  if Path.Contains('://') then Exit(False); // handled as a native stream URL
  if Path = '' then Exit(False);
  if Path.Contains(#0) then Exit;
  try
    Name := Path.Replace('/', '\');
    if StartsStr('\\', Name) or StartsStr('\??\', Name) then Exit;
    // GetFullPath resolves names against the process directory; it does not
    // open the file or contact a share. This also catches relative UNC paths.
    Name := TPath.GetFullPath(Name);
    if StartsStr('\\', Name) or (Length(Name) < 2) or (Name[2] <> ':') then Exit;
    Drive := Copy(Name, 1, 2);
    Device[0] := #0;
    // Query the DOS symbolic link in the local object namespace. Do not use
    // GetDriveType/WNetGetUniversalName or an attribute probe on the UI thread.
    if QueryDosDevice(PChar(Drive), @Device[0], Length(Device)) = 0 then Exit;
    Target := string(PChar(@Device[0])); // only the first/current mapping
    // A whitelist keeps SMB/MUP, WebDAV, third-party redirectors, missing
    // mappings and SUBST aliases on the worker path without probing a server.
    // Optical/unknown devices also defer to avoid a synchronous spin-up.
    Result := not StartsText('\Device\HarddiskVolume', Target);
  except
    // Malformed paths and failed name queries are for the native open/error
    // path. They cannot force a synchronous remote preflight as a fallback.
    Result := True;
  end;
end;

function ReadMediaFileIdentity(const Path: string; out Key: string;
  out Size, Modified: Int64): Boolean;
var Data: TWin32FileAttributeData;
begin
  Result := False; Key := ''; Size := 0; Modified := 0;
  if (Path = '') or Path.Contains('://') then Exit;
  if not GetFileAttributesEx(PChar(Path), GetFileExInfoStandard, @Data) or
    ((Data.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT)) <> 0) or
    (Data.nFileSizeHigh > Cardinal(High(Int64) shr 32)) then Exit;
  Size := (Int64(Data.nFileSizeHigh) shl 32) or Data.nFileSizeLow;
  Modified := (Int64(Data.ftLastWriteTime.dwHighDateTime) shl 32) or Data.ftLastWriteTime.dwLowDateTime;
  Key := MediaFileKey(Path, Size, Modified);
  Result := True;
end;

function IsLocalMediaExtension(const Extension: string): Boolean;
begin
  Result := MatchText(Extension,['.mp4','.mkv','.avi','.mov','.wmv','.flv','.webm','.ts','.m2ts',
    '.vob','.3gp','.mpg','.mpeg','.ogv','.mp3','.flac','.wav','.aac','.m4a','.ogg',
    '.wma','.opus','.alac','.aiff','.ape']);
end;

function FindNextLocalEpisode(const Current: string; const Cancelled: TFunc<Boolean>): string;
var Search: TSearchRec; ErrorCode: Integer;
begin
  Result:='';
  if Current.Contains('://') or not FileExists(Current) then Exit;
  var NowName:=ParseMediaName(Current);
  if not NowName.IsEpisode or (NowName.Title='') then Exit;
  var Directory:=ExtractFilePath(TPath.GetFullPath(Current));
  var Count:=0;
  if FindFirst(Directory+'*',faAnyFile,Search)<>0 then Exit;
  try
    repeat
      if Assigned(Cancelled) and Cancelled() then Exit('');
      Inc(Count); if Count>4096 then Exit('');
      if (Search.Attr and (faDirectory or faSymLink))<>0 then Continue;
      if not IsLocalMediaExtension(ExtractFileExt(Search.Name)) then Continue;
      var Candidate:=ParseMediaName(Search.Name);
      if Candidate.IsEpisode and SameText(Candidate.Title,NowName.Title) and
        (Candidate.Season=NowName.Season) and (Candidate.Episode=NowName.Episode+1) then
      begin
        // Multiple editions need explicit selection, never a guessed autoplay.
        if Result<>'' then Exit('');
        Result:=Directory+Search.Name;
      end;
    until not NextMediaEntry(Search, ErrorCode);
    if ErrorCode <> ERROR_NO_MORE_FILES then Result := '';
  finally System.SysUtils.FindClose(Search); end;
end;

function FindMatchingExternalAudio(const Current: string; const PreferredLanguage: string;
  const Cancelled: TFunc<Boolean>): TArray<string>;
var Search: TSearchRec;
begin
  Result:=nil;
  if Current.Contains('://') or not FileExists(Current) then Exit;
  var Directory:=ExtractFilePath(TPath.GetFullPath(Current));
  var Base:=TPath.GetFileNameWithoutExtension(Current);
  var Matches:=TList<string>.Create;
  try
    if FindFirst(Directory+Base+'*',faAnyFile,Search)<>0 then Exit;
    try
      var Count:=0;
      repeat
        if Assigned(Cancelled) and Cancelled() then Exit;
        Inc(Count); if Count>4096 then Break;
        if (Search.Attr and (faDirectory or faSymLink))<>0 then Continue;
        if not MatchText(ExtractFileExt(Search.Name),['.aac','.ac3','.eac3','.dts','.m4a','.flac','.mp3','.wav','.opus']) then Continue;
        var Stem:=TPath.GetFileNameWithoutExtension(Search.Name);
        if not SameText(Stem,Base) and not StartsText(Base+'.',Stem) and not StartsText(Base+' ',Stem) then Continue;
        if SameText(Directory+Search.Name,Current) then Continue;
        var Preferred := False;
        // Match a language tag after the media stem, not a substring of its
        // title (for example "ar" inside "Wars").
        var Suffix := Copy(Stem, Length(Base) + 1, MaxInt).Replace('_', '.').Replace(' ', '.');
        for var Language in PreferredLanguage.Split([',', ';', ' ']) do
          for var Token in Suffix.Split(['.']) do
            if (Language <> '') and SameText(Token, Language) then Preferred := True;
        if Preferred then Matches.Insert(0,Directory+Search.Name)
        else Matches.Add(Directory+Search.Name);
        if Matches.Count=32 then Break;
      until FindNext(Search)<>0;
    finally System.SysUtils.FindClose(Search); end;
    Result:=Matches.ToArray;
  finally Matches.Free; end;
end;

end.
