unit RuntimeComponents;

interface

uses Vcl.Forms, System.SysUtils;

function PlaybackPluginsInstalled: Boolean;
function PlaybackPluginsPath: string;
procedure ApplyPendingComponents;
// UI-thread registration: all legacy entry points open the approved manager.
procedure SetRuntimeComponentsManager(const Handler:TProc);
procedure ShowRuntimeComponents(Owner: TForm);
type
  // Total = 0: how long this phase takes is not known.
  TComponentStep = reference to procedure(const Phase: string; Done, Total: Int64);
// Both download a pinned package of the components-v1 release, check its size and
// SHA-256 and put it in place; raise on failure, EAbort when cancelled. Workers only.
// Lite: the full LibVLC plugin pack for the bundled libvlc.dll, used at the next start.
procedure DownloadFullPlaybackPlugins(const Step: TComponentStep; const Cancel: TFunc<Boolean>);
procedure DownloadMediaTools(const Step: TComponentStep; const Cancel: TFunc<Boolean>);
function PlaybackPluginsPending: Boolean;
const
  PluginsPackageBytes = 65547486;
  ToolsPackageBytes = 14521368;
function FullPlaybackPluginsInstalled: Boolean;

implementation

uses System.Classes, System.IOUtils, System.Zip, System.Hash, System.RegularExpressions,
  System.Net.HttpClient, PlayerDialogs, PlayerPaths, PlaybackRuntimeCatalog, MediaToolRuntime;

var RuntimeComponentsManager:TProc;

const
  DownloadBase = 'https://github.com/Diagoo1/VLC-Modern/releases/download/components-v1/';
  // Bundled LibVLC 3.0.24 (official libvlc.dll; libvlccore + libvpx rebuilt, see docs/ai/LIBVLC_UPSTREAM.md).
  // A plugin package is accepted only for this exact libvlc.dll; update both lines together.
  BundledLibVLCDigest = '0EAC5CCD4C57A52318D4872D54921A226BB1EC2663EDBFE20A0FB4C930BD9444';
  PluginsAsset = 'VLC-Modern-LibVLC3-0EAC5CCD-x86-Plugins.zip';
  PluginsDigest = 'sha256:6490dbb5fe45f80ab6cb61714e9f35c5f826d9cbb9438849b322c87d40c01cc3';
  // FFmpeg and ffprobe for Windows 7 and later (docs/ai: mediatool-win7-x86).
  ToolsAsset = 'VLC-Modern-MediaTools-Win7-x86.zip';
  ToolsDigest = 'sha256:190622839d0e58d2aeacf94260f938f141917c1349bffee33cbbae26d9edb507';
  ToolsManifest = '1d432abc5eabd049267d48a322857945146ecccea60fafd2f0e3f792c0c75ce5';

function AppPath(const Name: string): string;
begin
  Result := PlayerDataPath(Name);
end;

function HasPlaybackPlugins(const Folder: string): Boolean;
begin
  Result := TDirectory.Exists(TPath.Combine(Folder, 'codec')) and
    TDirectory.Exists(TPath.Combine(Folder, 'audio_output')) and
    TDirectory.Exists(TPath.Combine(Folder, 'video_output'));
end;

function HasFullPlaybackPlugins: Boolean;
begin
  var Folder := PlaybackPluginsPath;
  Result := HasPlaybackPlugins(Folder) and
    not TFile.Exists(TPath.Combine(Folder, '.lite-baseline'));
end;
function PlaybackPluginsInstalled: Boolean;
begin
  Result := HasPlaybackPlugins(PlaybackPluginsPath);
end;

function PlaybackPluginsPath: string;
begin
  var Loaded:=LoadedPlaybackRuntimePath;
  if Loaded<>'' then Exit(TPath.Combine(Loaded,'plugins'));
{$IFDEF WIN64}
  Result:=BundledPath('plugins');
{$ELSE}
  Result := ComponentPath('plugins');
{$ENDIF}
  if not HasPlaybackPlugins(Result) then
    Result := BundledPath('plugins-basic');
end;

procedure ApplyPendingComponents;
var Current, Pending, Backup: string;
begin
{$IFDEF WIN64}
  // Legacy pending plugin archives are pinned x86. Win64 imports a complete
  // separately verified DLL pair and plugins through PlaybackRuntimeCatalog.
  Exit;
{$ENDIF}
  if LoadedPlaybackRuntimePath<>'' then Exit;
  // A download that was cut off with the program leaves its folder behind.
  try
    for var Remains in TDirectory.GetDirectories(ExtractFileDir(AppPath('x')), '.components-{*}') do TDirectory.Delete(Remains, True);
  except end;
  Current := AppPath('plugins');
  Pending := AppPath('plugins.pending');
  Backup := AppPath('maintenance\plugins-rollback');

  // Recover an interrupted swap before considering a staged update again.
  if not TDirectory.Exists(Current) and HasPlaybackPlugins(Backup) then
  begin
    TDirectory.Move(Backup, Current);
    Exit;
  end;

  if not TDirectory.Exists(Pending) then Exit;
  if not HasPlaybackPlugins(Pending) or
     not TFile.Exists(TPath.Combine(Pending, '.release-digest')) then
    raise Exception.Create('The staged plugin update is incomplete. The installed set was kept.');

  if TDirectory.Exists(Current) then
  begin
    TDirectory.CreateDirectory(TPath.GetDirectoryName(Backup));
    if TDirectory.Exists(Backup) then TDirectory.Delete(Backup, True);
    TDirectory.Move(Current, Backup);
  end;
  try
    TDirectory.Move(Pending, Current);
  except
    if HasPlaybackPlugins(Backup) and not TDirectory.Exists(Current) then
      TDirectory.Move(Backup, Current);
    raise;
  end;
end;

type
  TDownloadMeter = class
    Step: TComponentStep;
    Cancel: TFunc<Boolean>;
    Size: Int64;
    procedure Receive(const Sender: TObject; AContentLength, AReadCount: Int64;
      var AAbort: Boolean);
  end;

procedure TDownloadMeter.Receive(const Sender: TObject; AContentLength, AReadCount: Int64;
  var AAbort: Boolean);
begin
  AAbort := AAbort or (AReadCount > Size) or (Assigned(Cancel) and Cancel());
  if not AAbort and (AContentLength = Size) then Step('Downloading', AReadCount, Size);
end;

// Downloads and unpacks a package beside the program data; the caller moves what
// it needs out of the folder and deletes the rest.
function FetchPackage(const Name, Digest: string; Size: Int64; const Allowed: string;
  const Step: TComponentStep; const Cancel: TFunc<Boolean>): string;

  procedure Check;
  begin
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('Cancelled');
  end;

begin
  Step('Connecting', 0, 0);
  Result := AppPath('.components-' + TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(Result);
  try
    var Archive := TPath.Combine(Result, 'download.zip');
    var Client := THTTPClient.Create;
    var Meter := TDownloadMeter.Create;
    try
      Client.UserAgent := 'VLCModern';
      Client.ConnectionTimeout := 10000;
      Client.ResponseTimeout := 30000;
      Meter.Step := Step;
      Meter.Cancel := Cancel;
      Meter.Size := Size;
      Client.OnReceiveData := Meter.Receive;
      var Status := 0;
      var Output := TFileStream.Create(Archive, fmCreate);
      try
        try
          Status := Client.Get(DownloadBase + Name, Output).StatusCode;
        except
          on E: Exception do
          begin
            Check;
            raise Exception.Create('The connection was interrupted. Try again.');
          end;
        end;
      finally Output.Free; end;
      Check;
      if Status = 404 then raise Exception.Create('This package is not online yet. Choose its folder from the menu instead.');
      if Status <> 200 then raise Exception.Create('GitHub is currently unavailable.');
    finally
      Client.OnReceiveData := nil;
      Meter.Free;
      Client.Free;
    end;
    Step('Checking the files', 0, 0);
    if (TFile.GetSize(Archive) <> Size) or
       not SameText('sha256:' + THashSHA2.GetHashStringFromFile(Archive), Digest) then
      raise Exception.Create('Package download failed verification.');
    Step('Installing', 0, 0);
    var Zip := TZipFile.Create;
    try
      Zip.Open(Archive, zmRead);
      var Bytes: Int64 := 0;
      for var I := 0 to Zip.FileCount - 1 do
      begin
        Check;
        var Entry := StringReplace(Zip.FileNames[I], '\', '/', [rfReplaceAll]);
        if Entry.EndsWith('/') then Continue;
        if not TRegEx.IsMatch(Entry, Allowed) then raise Exception.Create('Unexpected file: ' + Entry);
        Inc(Bytes, Zip.FileInfo[I].UncompressedSize);
        if Bytes > 260 * 1024 * 1024 then raise Exception.Create('Package is too large.');
        Zip.Extract(I, TPath.Combine(Result, 'payload'), True);
      end;
    finally Zip.Free; end;
    TFile.Delete(Archive);
  except
    TDirectory.Delete(Result, True);
    raise;
  end;
end;

procedure DownloadFullPlaybackPlugins(const Step: TComponentStep; const Cancel: TFunc<Boolean>);
begin
{$IFDEF WIN64}
  raise Exception.Create('Import a complete verified x64 LibVLC 3 runtime. The legacy plugin download is x86 only.');
{$ENDIF}
  if LoadedPlaybackRuntimePath<>'' then raise Exception.Create('The imported runtime owns its matching plugins. Import a complete replacement runtime instead.');
  if not SameText(THashSHA2.GetHashStringFromFile(BundledPath('libvlc.dll')), BundledLibVLCDigest) then
    raise Exception.Create('The plugin package is for a different LibVLC build.');
  var Target := AppPath('plugins.pending');
  if TDirectory.Exists(Target) then Exit;
  var Stage := FetchPackage(PluginsAsset, PluginsDigest, PluginsPackageBytes,
    '^(plugins\.dat|[a-zA-Z0-9_]+/[a-zA-Z0-9_-]+\.dll|access/libbluray-(awt-)?j2se-[0-9.]+\.jar)$', Step, Cancel);
  try
    var Path := TPath.Combine(Stage, 'payload');
    if not HasPlaybackPlugins(Path) then raise Exception.Create('The plugin package is incomplete.');
    TFile.WriteAllText(TPath.Combine(Path, '.release-digest'), PluginsDigest);
    TDirectory.Move(Path, Target);
  finally TDirectory.Delete(Stage, True); end;
end;

procedure DownloadMediaTools(const Step: TComponentStep; const Cancel: TFunc<Boolean>);
var ErrorText: string;
begin
  var Stage := FetchPackage(ToolsAsset, ToolsDigest, ToolsPackageBytes,
    '^(ffmpeg\.exe|ffprobe\.exe|media-tools\.json|[A-Z0-9-]+\.txt)$', Step, Cancel);
  try
    if not ApproveMediaToolFolder(TPath.Combine(Stage, 'payload'), ToolsManifest, Cancel, nil, ErrorText) then
    begin
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('Cancelled');
      raise Exception.Create(ErrorText);
    end;
  finally TDirectory.Delete(Stage, True); end;
end;

function PlaybackPluginsPending: Boolean;
begin
  Result := TDirectory.Exists(AppPath('plugins.pending'));
end;

function FullPlaybackPluginsInstalled: Boolean;
begin
  Result := HasFullPlaybackPlugins;
end;

procedure SetRuntimeComponentsManager(const Handler:TProc);
begin RuntimeComponentsManager:=Handler;end;

procedure ShowRuntimeComponents(Owner:TForm);
begin
  var Handler:=RuntimeComponentsManager;
  if Assigned(Handler) then Handler()
  else PlayerMessage('The approved optional-component manager is not available yet. Try again after player startup.');
end;

end.
