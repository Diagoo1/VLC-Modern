#ifndef Edition
  #error Define Edition as Full or Lite
#endif
#ifndef Payload
  #error Define the absolute payload directory
#endif
#ifndef OutputPath
  #error Define the absolute output directory
#endif
#if Edition == "Lite"
  #ifndef PluginsArchive
    #error Define PluginsArchive and PluginsSHA (matching LibVLC plugin package)
  #endif
#endif

#ifdef TestBuild
  #define InstallId "VLCModern.Installer.Fixture"
  #define RegisteredName "VLC Modern Installer Fixture"
  #define Capabilities "Software\Orvana\VLCModernInstallerFixture\Capabilities"
  #define MediaProgId "VLCModern.MediaFile.InstallerFixture"
#else
  #define InstallId "VLCModern.Win32"
  #define RegisteredName "VLC Modern"
  #define Capabilities "Software\Orvana\VLCModern\Capabilities"
  #define MediaProgId "VLCModern.MediaFile"
#endif

#ifdef TestBuild
  #define RegRoot "HKCU"
#else
  #define RegRoot "HKLM"
#endif

#define BinaryVersion GetVersionNumbersString(Payload + "\VLCModern.exe")
#if BinaryVersion == "" || BinaryVersion == "0.0.0.0" || Copy(BinaryVersion, Len(BinaryVersion)-1, 2) != ".0"
  #error VLCModern.exe must embed a release version with a zero fourth component
#endif
#define ReleaseVersion Copy(BinaryVersion, 1, Len(BinaryVersion)-2)

[Setup]
AppId={#InstallId}
AppName={#RegisteredName}
AppVersion={#ReleaseVersion}
VersionInfoVersion={#BinaryVersion}
AppVerName={#RegisteredName} {#ReleaseVersion} ({#Edition})
AppPublisher=Tarek Sadek
AppCopyright=Copyright (C) 2026 Tarek Sadek. Licensed under GPL-3.0-or-later.
AppPublisherURL=https://diagoo1.github.io/VLC-Modern/
AppSupportURL=https://github.com/Diagoo1/VLC-Modern/issues
AppUpdatesURL=https://github.com/Diagoo1/VLC-Modern/releases
DefaultDirName={autopf}\{#RegisteredName}
UsePreviousAppDir=yes
DefaultGroupName={#RegisteredName}
DisableProgramGroupPage=yes
#ifdef TestBuild
; Test fixture installs per user (no elevation) so upgrade/relaunch can be exercised safely.
PrivilegesRequired=lowest
#else
PrivilegesRequired=admin
UsedUserAreasWarning=no
#endif
; Win32 build: runs on 32- and 64-bit Windows 7 SP1 and later.
MinVersion=6.1sp1
ChangesAssociations=yes
SetupIconFile=..\res\app_icon.ico
UninstallDisplayIcon={app}\VLCModern.exe
OutputDir={#OutputPath}
OutputBaseFilename=VLC-Modern-v{#ReleaseVersion}-Setup-{#Edition}-Windows
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
#if Edition == "Lite"
ArchiveExtraction=full
#endif

[INI]
Filename: "{app}\VLCModern.installed.ini"; Section: "Installation"; Key: "Scope"; String: "Machine"; Flags: uninsdeletesection

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
#if Edition == "Lite"
Name: "downloadplugins"; Description: "Download playback plugins (video, audio, subtitles and streaming)"; GroupDescription: "Optional downloads during setup"; Flags: unchecked
Name: "downloadffmpeg"; Description: "Download FFmpeg (frame-accurate MP4 clipping)"; GroupDescription: "Optional downloads during setup"; Flags: unchecked; Check: IsWin64
#endif

[Files]
; The payload is the verified release stage (tools/publish-prep.ps1): app, LibVLC runtime,
; native helpers, web client and licences. Lite carries the starter plugin set only.
Source: "{#Payload}\*"; DestDir: "{app}"; Excludes: "\plugins\*"; Flags: ignoreversion recursesubdirs createallsubdirs
#if Edition == "Full"
Source: "{#Payload}\plugins\*"; DestDir: "{app}\plugins"; Flags: ignoreversion recursesubdirs createallsubdirs
#else
Source: "{#Payload}\plugins\*"; DestDir: "{app}\plugins"; Flags: ignoreversion recursesubdirs createallsubdirs; Check: InstallStarterPlugins
#endif

[Icons]
Name: "{autoprograms}\{#RegisteredName}"; Filename: "{app}\VLCModern.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\{#RegisteredName}"; Filename: "{app}\VLCModern.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Registry]
Root: {#RegRoot}; Subkey: "Software\Classes\{#MediaProgId}"; ValueType: string; ValueData: "VLC Modern media"; Flags: uninsdeletekey
Root: {#RegRoot}; Subkey: "Software\Classes\{#MediaProgId}\DefaultIcon"; ValueType: string; ValueData: """{app}\VLCModern.exe"",0"
Root: {#RegRoot}; Subkey: "Software\Classes\{#MediaProgId}\shell\open"; ValueType: none; ValueName: ""; Flags: deletevalue
Root: {#RegRoot}; Subkey: "Software\Classes\{#MediaProgId}\shell\open\command"; ValueType: string; ValueData: """{app}\VLCModern.exe"" ""%1"""
Root: {#RegRoot}; Subkey: "Software\Classes\{#MediaProgId}\shell\enqueue"; ValueType: none; Flags: deletekey
Root: {#RegRoot}; Subkey: "{#Capabilities}"; ValueType: string; ValueName: "ApplicationName"; ValueData: "{#RegisteredName}"; Flags: uninsdeletekey
Root: {#RegRoot}; Subkey: "{#Capabilities}"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Video and audio player with network streams and IPTV"
Root: {#RegRoot}; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "{#RegisteredName}"; ValueData: "{#Capabilities}"; Flags: uninsdeletevalue

Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".mp4"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".mkv"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".avi"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".mov"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".wmv"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".flv"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".webm"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".ts"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".m2ts"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".vob"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.vob\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".3gp"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".mpg"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.mpg\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".mpeg"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".ogv"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".mp3"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.mp3\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".flac"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.flac\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".wav"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.wav\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".aac"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.aac\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".m4a"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.m4a\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".ogg"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.ogg\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".wma"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.wma\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".opus"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.opus\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".m3u"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.m3u\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".m3u8"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.m3u8\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: {#RegRoot}; Subkey: "{#Capabilities}\FileAssociations"; ValueType: string; ValueName: ".pls"; ValueData: "{#MediaProgId}"
Root: {#RegRoot}; Subkey: "Software\Classes\.pls\OpenWithProgids"; ValueType: string; ValueName: "{#MediaProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty

; The player writes its right-click entries for each user itself (Settings, Associations); here they only leave with it.
Root: HKCU; Subkey: "Software\Classes\Directory\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Directory\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mp4\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mp4\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mkv\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mkv\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.avi\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.avi\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mov\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mov\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.wmv\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.wmv\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.flv\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.flv\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.webm\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.webm\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.ts\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.ts\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.m2ts\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.m2ts\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.vob\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.vob\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.3gp\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.3gp\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mpg\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mpg\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mpeg\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mpeg\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.ogv\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.ogv\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mp3\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.mp3\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.flac\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.flac\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.wav\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.wav\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.aac\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.aac\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.m4a\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.m4a\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.ogg\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.ogg\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.wma\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.wma\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.opus\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.opus\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.m3u\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.m3u\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.m3u8\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.m3u8\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.pls\shell\VLCModern.Play"; ValueType: none; Flags: dontcreatekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.pls\shell\VLCModern.Add"; ValueType: none; Flags: dontcreatekey uninsdeletekey

[Run]
; Windows checks a new program and its files at first use, for seconds: do it now, not at the first opening.
Filename: "{app}\VLCModern.exe"; Parameters: "/precheck"; WorkingDir: "{app}"; StatusMsg: "Preparing VLC Modern..."; Flags: runhidden
; In-app update runs Setup with /SILENT /RELAUNCH=1: start the player again as the signed-in user.
Filename: "{app}\VLCModern.exe"; WorkingDir: "{app}"; Flags: nowait runasoriginaluser; Check: RelaunchAfterUpdate
Filename: "{app}\VLCModern.exe"; WorkingDir: "{app}"; Description: "Launch VLC Modern"; Flags: nowait postinstall skipifsilent runasoriginaluser
Filename: "ms-settings:defaultapps?registeredAppMachine=VLC%20Modern"; Description: "Open Windows Default Apps to choose file associations"; Flags: shellexec nowait postinstall skipifsilent runasoriginaluser unchecked

[InstallDelete]
; Plugins are bound to the exact libvlccore build: an upgrade never keeps plugins of another
; LibVLC version (stale DLLs crash or break playback). Lite re-downloads the matching set.
Type: filesandordirs; Name: "{app}\plugins"; Check: ReplacePlugins
Type: filesandordirs; Name: "{app}\plugins.pending"
Type: filesandordirs; Name: "{app}\maintenance\plugins-rollback"
Type: files; Name: "{app}\tools\quickjs-ng\qjs.exe"
Type: files; Name: "{app}\tools\quickjs-ng\LICENSE"
Type: dirifempty; Name: "{app}\tools\quickjs-ng"
Type: files; Name: "{app}\tools\node\node.exe"
Type: files; Name: "{app}\tools\node\LICENSE"
Type: dirifempty; Name: "{app}\tools\node"

[UninstallDelete]
Type: files; Name: "{app}\VLCModern.installed.ini"
; Lite can create these runtime folders after installation.
Type: filesandordirs; Name: "{app}\plugins"
Type: filesandordirs; Name: "{app}\plugins.pending"
Type: filesandordirs; Name: "{app}\maintenance\plugins-rollback"
Type: dirifempty; Name: "{app}\maintenance"
Type: filesandordirs; Name: "{app}\tools"
Type: dirifempty; Name: "{app}"

[Code]
function RelaunchAfterUpdate: Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;

function ReplacePlugins: Boolean;
var Stamp: AnsiString;
begin
  // Keep a Lite user's downloaded full set only when it belongs to this exact LibVLC build.
  Result := True;
#if Edition == "Lite"
  if LoadStringFromFile(ExpandConstant('{app}\plugins\.release-digest'), Stamp) then
    Result := Trim(String(Stamp)) <> 'sha256:{#PluginsSHA}';
#endif
end;

#if Edition == "Lite"
const
#ifdef OfflineFixture
  #ifndef TestBuild
    #error OfflineFixture requires TestBuild
  #endif
  ReleaseURL = 'http://127.0.0.1:9/';
#else
  ReleaseURL = 'https://github.com/Diagoo1/VLC-Modern/releases/download/components-v1/';
#endif
  PluginsArchive = '{#PluginsArchive}';
  PluginsSHA = '{#PluginsSHA}';
  FFmpegArchive = 'VLC-Modern-FFmpeg-Windows-x64.zip';
  FFmpegSHA = '609355d6ca814f0c8fb3f4089825846ef86df1ffffe0f850e573645ded20e132';

function DownloadProgress(const URL, FileName: String; const Bytes, Total: Int64): Boolean;
begin
  if Total > 0 then
    WizardForm.ProgressGauge.Position := WizardForm.ProgressGauge.Max * Bytes div Total;
  Result := True;
end;

function InstallStarterPlugins: Boolean;
begin
  Result := not FileExists(ExpandConstant('{app}\plugins\.release-digest'));
end;

function InstallComponent(const Name, Archive, Hash: String; IsPlugins: Boolean): Boolean;
var
  Stage, Target: String;
begin
  Result := False;
  Stage := ExpandConstant('{app}\.setup-') + ExtractFileName(ExpandConstant('{tmp}'));
  try
    if IsPlugins then begin
      Target := ExpandConstant('{app}\plugins');
      if DirExists(Target) and not FileExists(Target + '\.lite-baseline') then begin
        Result := True;
        Exit;
      end;
    end else begin
      Target := ExpandConstant('{app}\tools');
      if FileExists(Target + '\ffmpeg.exe') then begin
        Result := True;
        Exit;
      end;
    end;
    WizardForm.StatusLabel.Caption := 'Downloading ' + Name + '...';
    WizardForm.ProgressGauge.Position := 0;
    DownloadTemporaryFile(ReleaseURL + Archive, Archive, Hash, @DownloadProgress);
    WizardForm.StatusLabel.Caption := 'Installing ' + Name + '...';
    if not ForceDirectories(Stage) then
      RaiseException('Could not create component staging directory');
    ExtractArchive(AddBackslash(ExpandConstant('{tmp}')) + Archive, Stage, '', True, nil);
    if IsPlugins then begin
      if not DirExists(Stage + '\codec') then
        RaiseException('Playback plugin archive is incomplete');
      if not SaveStringToFile(Stage + '\.release-digest', 'sha256:' + Hash, False) then
        RaiseException('Could not write playback plugins revision');
      if DirExists(Target) and not RenameFile(Target, Stage + '-starter') then
        RaiseException('Could not stage the starter plugins');
      if not RenameFile(Stage, Target) then begin
        if DirExists(Stage + '-starter') then
          RenameFile(Stage + '-starter', Target);
        RaiseException('Could not activate playback plugins');
      end;
      if DirExists(Stage + '-starter') then
        DelTree(Stage + '-starter', True, True, True);
    end else begin
      if not FileExists(Stage + '\ffmpeg.exe') then
        RaiseException('FFmpeg archive is incomplete');
      if not ForceDirectories(Target) or
         not FileCopy(Stage + '\FFmpeg-NOTICE.txt', Target + '\FFmpeg-NOTICE.txt', False) or
         not FileCopy(Stage + '\FFmpeg-license-notice.txt', Target + '\FFmpeg-license-notice.txt', False) or
         not SaveStringToFile(Target + '\.ffmpeg-release-digest', 'sha256:' + Hash, False) or
         not RenameFile(Stage + '\ffmpeg.exe', Target + '\ffmpeg.exe') then
        RaiseException('Could not activate FFmpeg');
    end;
    Log(Name + ' installed');
    Result := True;
  except
    Log(Name + ' was skipped: ' + GetExceptionMessage);
  end;
  if DirExists(Stage) then
    DelTree(Stage, True, True, True);
end;

procedure CurStepChanged(Step: TSetupStep);
var
  Missing: Boolean;
begin
  if Step <> ssPostInstall then
    Exit;
  Missing := False;
  if WizardIsTaskSelected('downloadplugins') then
    Missing := not InstallComponent('Playback plugins', PluginsArchive, PluginsSHA, True);
  if WizardIsTaskSelected('downloadffmpeg') then
    if not InstallComponent('FFmpeg', FFmpegArchive, FFmpegSHA, False) then
      Missing := True;
  if Missing and not WizardSilent then
    MsgBox('VLC Modern was installed. Some optional components could not be downloaded. You can retry later from Preferences > Components.', mbInformation, MB_OK);
end;
#endif
