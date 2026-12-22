unit NetworkBrowse;

// Folder listings for the network browser (Media > Browse Network). Call on a
// background worker only: SMB/FTP can block for the network timeout.
// SMB uses the current Windows logon; FTP uses WinINet (Windows 7 SP1 OK).
// Credentials are passed in by the caller and never stored here.

interface

uses System.SysUtils;

type
  TBrowseEntry = record
    Name, Path: string;
    Folder: Boolean;
    Size: Int64;
  end;
  TBrowseEntries = TArray<TBrowseEntry>;

  TFtpLocation = record
    Host: string;
    Port: Word;
    Dir: string; // always starts and ends with '/'
  end;

function IsBrowsableMediaName(const Name: string): Boolean;
function ListSmbFolder(const Folder: string): TBrowseEntries;
function ParseFtpAddress(const Text: string; out Location: TFtpLocation; out User: string): Boolean;
function ListFtpFolder(const Location: TFtpLocation; const User, Password: string): TBrowseEntries;
function FtpMediaURL(const Location: TFtpLocation; const Name: string): string;
function FtpParentDir(const Dir: string): string;

implementation

uses Winapi.Windows, Winapi.WinInet, System.Classes, System.StrUtils, System.Generics.Collections,
  System.Generics.Defaults, System.NetEncoding;

const
  MediaExtensions: array[0..36] of string = ('.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm',
    '.ts', '.m2ts', '.mts', '.vob', '.3gp', '.mpg', '.mpeg', '.ogv', '.m4v', '.divx', '.rm', '.rmvb',
    '.mp3', '.flac', '.wav', '.aac', '.m4a', '.ogg', '.wma', '.opus', '.ac3', '.dts', '.mka', '.ape',
    '.iso', '.m3u', '.m3u8', '.pls', '.xspf', '.asf');
  MaxEntries = 5000;

function StrCmpLogicalW(psz1, psz2: PWideChar): Integer; stdcall; external 'shlwapi.dll';

function IsBrowsableMediaName(const Name: string): Boolean;
begin
  Result := MatchText(LowerCase(ExtractFileExt(Name)), MediaExtensions);
end;

procedure SortEntries(var Entries: TBrowseEntries);
begin
  TArray.Sort<TBrowseEntry>(Entries, TComparer<TBrowseEntry>.Construct(
    function(const A, B: TBrowseEntry): Integer
    begin
      if A.Folder <> B.Folder then Exit(Ord(B.Folder) - Ord(A.Folder)); // folders first
      Result := StrCmpLogicalW(PWideChar(A.Name), PWideChar(B.Name));
    end));
end;

function ListSmbFolder(const Folder: string): TBrowseEntries;
var Search: TSearchRec;
begin
  Result := nil;
  var Root := IncludeTrailingPathDelimiter(Folder);
  if FindFirst(Root + '*', faAnyFile, Search) <> 0 then
    raise EInOutError.Create('The network folder is not accessible.');
  try
    repeat
      if (Search.Name = '.') or (Search.Name = '..') then Continue;
      if (Search.Attr and (faHidden or faSysFile)) <> 0 then Continue;
      var E: TBrowseEntry;
      E.Name := Search.Name; E.Path := Root + Search.Name;
      E.Folder := (Search.Attr and faDirectory) <> 0; E.Size := Search.Size;
      if E.Folder or IsBrowsableMediaName(E.Name) then Result := Result + [E];
    until (FindNext(Search) <> 0) or (Length(Result) >= MaxEntries);
  finally System.SysUtils.FindClose(Search); end;
  SortEntries(Result);
end;

function ParseFtpAddress(const Text: string; out Location: TFtpLocation; out User: string): Boolean;
begin
  Result := False; User := '';
  var S := Trim(Text);
  if StartsText('ftp://', S) then S := Copy(S, 7, MaxInt);
  if S = '' then Exit;
  var Slash := Pos('/', S);
  var HostPart := S; var DirPart: string := '/';
  if Slash > 0 then begin HostPart := Copy(S, 1, Slash - 1); DirPart := Copy(S, Slash, MaxInt); end;
  var At := LastDelimiter('@', HostPart);
  if At > 0 then
  begin
    User := TNetEncoding.URL.Decode(Copy(HostPart, 1, At - 1));
    if Pos(':', User) > 0 then User := Copy(User, 1, Pos(':', User) - 1); // never take a password from the address
    HostPart := Copy(HostPart, At + 1, MaxInt);
  end;
  Location.Port := INTERNET_DEFAULT_FTP_PORT;
  var Colon := Pos(':', HostPart);
  if Colon > 0 then
  begin
    var P: Integer;
    if not TryStrToInt(Copy(HostPart, Colon + 1, MaxInt), P) or (P < 1) or (P > 65535) then Exit;
    Location.Port := P; HostPart := Copy(HostPart, 1, Colon - 1);
  end;
  if (HostPart = '') or HostPart.Contains(' ') then Exit;
  Location.Host := HostPart;
  DirPart := TNetEncoding.URL.Decode(DirPart);
  if not EndsStr('/', DirPart) then DirPart := DirPart + '/';
  Location.Dir := DirPart;
  Result := True;
end;

function EncodeSegment(const S: string): string;
begin
  Result := TNetEncoding.URL.Encode(S).Replace('+', '%20');
end;

function FtpMediaURL(const Location: TFtpLocation; const Name: string): string;
begin
  Result := 'ftp://' + Location.Host;
  if Location.Port <> INTERNET_DEFAULT_FTP_PORT then Result := Result + ':' + IntToStr(Location.Port);
  for var Part in (Location.Dir + Name).Split(['/']) do
    if Part <> '' then Result := Result + '/' + EncodeSegment(Part);
end;

function FtpParentDir(const Dir: string): string;
begin
  var D := Dir;
  if EndsStr('/', D) then Delete(D, Length(D), 1);
  var P := LastDelimiter('/', D);
  if P <= 1 then Exit('/');
  Result := Copy(D, 1, P);
end;

function ListFtpFolder(const Location: TFtpLocation; const User, Password: string): TBrowseEntries;
var Session, Connection, Find: HINTERNET; Data: TWin32FindData; Timeout: DWORD;
begin
  Result := nil;
  Session := InternetOpen('VLC Modern', INTERNET_OPEN_TYPE_PRECONFIG, nil, nil, 0);
  if Session = nil then RaiseLastOSError;
  try
    Timeout := 15000;
    InternetSetOption(Session, INTERNET_OPTION_CONNECT_TIMEOUT, @Timeout, SizeOf(Timeout));
    InternetSetOption(Session, INTERNET_OPTION_RECEIVE_TIMEOUT, @Timeout, SizeOf(Timeout));
    var U := User; var P := Password;
    if U = '' then begin U := 'anonymous'; P := 'anonymous@'; end;
    Connection := InternetConnect(Session, PChar(Location.Host), Location.Port, PChar(U), PChar(P),
      INTERNET_SERVICE_FTP, INTERNET_FLAG_PASSIVE, 0);
    if Connection = nil then raise EInOutError.Create('Could not sign in to the FTP server.');
    try
      if not FtpSetCurrentDirectory(Connection, PChar(Location.Dir)) then
        raise EInOutError.Create('The FTP folder is not accessible.');
      Find := FtpFindFirstFile(Connection, nil, Data, INTERNET_FLAG_RELOAD, 0);
      if Find <> nil then
      try
        repeat
          var Name := string(Data.cFileName);
          if (Name = '.') or (Name = '..') or (Name = '') then Continue;
          var E: TBrowseEntry;
          E.Name := Name;
          E.Folder := (Data.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY) <> 0;
          E.Size := Int64(Data.nFileSizeHigh) shl 32 or Data.nFileSizeLow;
          E.Path := FtpMediaURL(Location, Name);
          if E.Folder or IsBrowsableMediaName(Name) then Result := Result + [E];
        until not InternetFindNextFile(Find, @Data) or (Length(Result) >= MaxEntries);
      finally InternetCloseHandle(Find); end;
    finally InternetCloseHandle(Connection); end;
  finally InternetCloseHandle(Session); end;
  SortEntries(Result);
end;

end.
