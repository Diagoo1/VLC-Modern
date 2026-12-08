unit PlayerPaths;

interface

function PlayerDataPath(const Name: string): string;
function PlayerCachePath(const Name: string): string;
function BundledPath(const Name: string): string;
function ComponentPath(const Name: string): string;
function PlayerPortableMode: Boolean;
function PlayerStorageDescription: string;

implementation

uses System.SysUtils, System.IOUtils, Winapi.Windows, Winapi.ShlObj;

var Portable, Installed: Boolean; ExecutableDirectory, LocalDirectory: string;

function ChildPath(const Root, Name: string): string;
begin
  // All callers supply application-relative names. Reject absolute paths,
  // drive-relative paths and traversal instead of allowing TPath.Combine to
  // silently replace the trusted storage root.
  if (Length(Name)>2048) or Name.Contains(':') or Name.Contains(#0) or
    ((Name<>'') and CharInSet(Name[1],['\','/'])) then
    raise EArgumentException.Create('Invalid application storage path');
  for var Part in Name.Replace('/','\').Split(['\']) do
    if (Part='..') then raise EArgumentException.Create('Invalid application storage path');
  if Name='' then Result:=ExcludeTrailingPathDelimiter(Root)
  else Result:=TPath.Combine(Root,Name);
end;

function BundledPath(const Name: string): string;
begin Result:=ChildPath(ExecutableDirectory,Name); end;

function PlayerPortableMode: Boolean;
begin Result:=Portable; end;

function PlayerDataPath(const Name: string): string;
begin
  if Installed and not Portable then Result:=ChildPath(LocalDirectory,Name)
  else Result:=BundledPath(Name);
end;

function PlayerCachePath(const Name: string): string;
begin
  if Portable then Result:=ChildPath(ChildPath(ExecutableDirectory,'Cache'),Name)
  else Result:=ChildPath(ChildPath(LocalDirectory,'Cache'),Name);
end;

function ComponentPath(const Name: string): string;
begin
  Result:=PlayerDataPath(Name);
  if not TFile.Exists(Result) and not TDirectory.Exists(Result) then Result:=BundledPath(Name);
end;

function PlayerStorageDescription: string;
begin
  if Portable then
    Result:='Portable: file settings, data and cache beside the executable. Credentials remain bound to the current Windows account.'
  else if Installed then Result:='Installed: per-user data/cache and registry settings.'
  else Result:='Legacy unpacked mode: data beside the executable, per-user cache and registry settings.';
end;

procedure InitializePaths;
var LocalData: array[0..MAX_PATH] of Char;
begin
  ExecutableDirectory:=ExcludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  Portable:=FileExists(TPath.Combine(ExecutableDirectory,'VLCModern.portable.ini'));
  Installed:=FileExists(TPath.Combine(ExecutableDirectory,'VLCModern.installed.ini'));
  if SHGetFolderPath(0,CSIDL_LOCAL_APPDATA,0,SHGFP_TYPE_CURRENT,@LocalData[0])<>S_OK then
    RaiseLastOSError;
  LocalDirectory:=TPath.Combine(string(PChar(@LocalData[0])),'VLC Modern');
  // The mode is fixed for this process. A marker takes effect after restart;
  // opening settings cannot unexpectedly switch storage while a worker writes.
end;

initialization
  InitializePaths;
end.
