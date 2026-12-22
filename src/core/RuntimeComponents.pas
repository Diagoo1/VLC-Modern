unit RuntimeComponents;

interface

uses Vcl.Forms, System.SysUtils;

function PlaybackPluginsInstalled: Boolean;
function PlaybackPluginsPath: string;
procedure ApplyPendingComponents;
// UI-thread registration: all legacy entry points open the approved manager.
procedure SetRuntimeComponentsManager(const Handler:TProc);
procedure ShowRuntimeComponents(Owner: TForm);
// Lite: downloads the full LibVLC plugin pack pinned to the bundled libvlc.dll from
// GitHub (components-v1), verifies size + SHA-256 and stages plugins.pending; it is
// applied at the next start. Worker thread only. Returns a status text; raises on failure.
function DownloadFullPlaybackPlugins(const Progress: TProc<string, Integer>): string;
function FullPlaybackPluginsInstalled: Boolean;

implementation

uses System.Classes, System.Math, System.Types, System.IOUtils, System.Zip, System.JSON,
  System.Hash, System.RegularExpressions, System.Net.HttpClient, Winapi.Windows, Winapi.GDIPAPI, Winapi.GDIPOBJ,
  Vcl.Controls, Vcl.Graphics, Vcl.StdCtrls, Vcl.ComCtrls, Vcl.FileCtrl, CurvedControls, PlayerDialogs, PlayerLanguage, LibVLC, PlayerPaths, PlatformMediaRuntime, PlaybackRuntimeCatalog, MediaToolRuntime;

var RuntimeComponentsManager:TProc;

const
  ReleaseAPI = 'https://api.github.com/repos/Diagoo1/VLC-Modern/releases/tags/components-v1';
  DownloadBase = 'https://github.com/Diagoo1/VLC-Modern/releases/download/components-v1/';
  // Bundled LibVLC 3.0.24 (official libvlc.dll; libvlccore + libvpx rebuilt, see docs/ai/LIBVLC_UPSTREAM.md).
  // A plugin package is accepted only for this exact libvlc.dll; update both lines together.
  BundledLibVLCDigest = '0EAC5CCD4C57A52318D4872D54921A226BB1EC2663EDBFE20A0FB4C930BD9444';
  PluginsAsset = 'VLC-Modern-LibVLC3-0EAC5CCD-x86-Plugins.zip';
  EncoderAsset = 'VLC-Modern-FFmpeg-Windows-x64.zip';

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
  TComponentProgress = reference to procedure(const Message: string; Percent: Integer);
  TDownloadMeter = class
    Progress: TComponentProgress;
    LastPercent: Integer;
    procedure Receive(const Sender: TObject; AContentLength, AReadCount: Int64;
      var AAbort: Boolean);
  end;

procedure TDownloadMeter.Receive(const Sender: TObject; AContentLength, AReadCount: Int64;
  var AAbort: Boolean);
begin
  if AContentLength <= 0 then Exit;
  if AReadCount > AContentLength then
  begin
    AAbort := True;
    Exit;
  end;
  var Percent := Integer(AReadCount * 100 div AContentLength);
  if (Percent < LastPercent + 5) and (Percent <> 100) then Exit;
  LastPercent := Percent;
  Progress('Downloading', Percent);
end;

function MatchesRevision(const Stamp, Digest: string): Boolean;
begin
  Result := TFile.Exists(Stamp) and SameText(Trim(TFile.ReadAllText(Stamp)), Digest);
end;

function RevisionText(const Stamp: string): string;
begin
  if not TFile.Exists(Stamp) then Exit(Translate('local build'));
  var Digest := Trim(TFile.ReadAllText(Stamp));
  if not TRegEx.IsMatch(Digest, '^sha256:[0-9a-fA-F]{64}$') then Exit(Translate('local build'));
  Result := Copy(Digest, 8, 8);
end;

function StageComponent(Client: THTTPClient; Assets: TJSONArray; Plugins: Boolean;
  const Progress: TComponentProgress): string;
var Name, Digest, Stamp, Archive, Stage, Target, Entry, Path: string;
    Asset: TJSONObject; Response: IHTTPResponse; Bytes, Size: Int64;
    Output: TFileStream; Zip: TZipFile; HasEncoder: Boolean; Meter: TDownloadMeter;
begin
  if Plugins then
  begin
{$IFDEF WIN64}
    raise Exception.Create('Import a complete verified x64 LibVLC 3 runtime. The legacy plugin download is x86 only.');
{$ENDIF}
    if LoadedPlaybackRuntimePath<>'' then raise Exception.Create('The imported runtime owns its matching plugins. Import a complete replacement runtime instead.');
    Name := PluginsAsset;
    Target := AppPath('plugins.pending');
    if not SameText(THashSHA2.GetHashStringFromFile(BundledPath('libvlc.dll')),
      BundledLibVLCDigest) then
      raise Exception.Create('The plugin package is for a different LibVLC build.');
  end
  else
  begin
    Name := EncoderAsset;
    Target := AppPath('tools');
  end;
  Asset := nil;
  for var Value in Assets do
    if (Value is TJSONObject) and SameText(TJSONObject(Value).GetValue<string>('name', ''), Name) then
    begin
      Asset := TJSONObject(Value);
      Break;
    end;
  if Asset = nil then raise Exception.Create('Package is unavailable on GitHub: ' + Name);
  Digest := Asset.GetValue<string>('digest', '');
  Size := Asset.GetValue<Int64>('size', 0);
  if not TRegEx.IsMatch(Digest, '^sha256:[0-9a-fA-F]{64}$') or
     (Size <= 0) or (Size > 160 * 1024 * 1024) then
    raise Exception.Create('The release package could not be verified.');
  if Plugins then Stamp := ComponentPath('plugins\.release-digest')
  else Stamp := TPath.Combine(TPath.GetDirectoryName(ComponentPath('tools\ffmpeg.exe')),
    '.ffmpeg-release-digest');
  if MatchesRevision(Stamp, Digest) and
     ((Plugins and PlaybackPluginsInstalled) or
      (not Plugins and TFile.Exists(ComponentPath('tools\ffmpeg.exe')))) then Exit(Translate('Up to date'));
  if Plugins and TDirectory.Exists(Target) then
  begin
    if MatchesRevision(TPath.Combine(Target, '.release-digest'), Digest) then
      Exit('Ready after restart');
    raise Exception.Create('Restart VLC Modern before staging another plugin version.');
  end;
  Progress('Downloading', 0);
  Stage := AppPath('.components-' + TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(Stage);
  Archive := TPath.Combine(Stage, 'download.zip');
  try
    Output := TFileStream.Create(Archive, fmCreate);
    try
      Meter := TDownloadMeter.Create;
      try
        Meter.Progress := Progress;
        Client.OnReceiveData := Meter.Receive;
        Response := Client.Get(DownloadBase + Name, Output);
        Bytes := Output.Size;
      finally
        Client.OnReceiveData := nil;
        Meter.Free;
      end;
    finally Output.Free; end;
    Progress('Verifying and unpacking', 100);
    if (Response.StatusCode <> 200) or (Bytes <> Size) or
       not SameText('sha256:' + THashSHA2.GetHashStringFromFile(Archive), Digest) then
      raise Exception.Create('Package download failed verification.');
    Path := TPath.Combine(Stage, 'payload');
    TDirectory.CreateDirectory(Path);
    Zip := TZipFile.Create;
    try
      Zip.Open(Archive, zmRead);
      Bytes := 0;
      HasEncoder := False;
      for var I := 0 to Zip.FileCount - 1 do
      begin
        Entry := StringReplace(Zip.FileNames[I], '\', '/', [rfReplaceAll]);
        if Entry.EndsWith('/') then Continue;
        if Plugins then
        begin
          if not SameText(Entry, 'plugins.dat') and
             not TRegEx.IsMatch(Entry, '^[a-zA-Z0-9_]+/[a-zA-Z0-9_-]+\.dll$') and
             not TRegEx.IsMatch(Entry, '^access/libbluray-(awt-)?j2se-[0-9.]+\.jar$') then
            raise Exception.Create('Unexpected plugin file: ' + Entry);
        end
        else if SameText(Entry, 'ffmpeg.exe') then HasEncoder := True
        else if not TRegEx.IsMatch(Entry, '^FFmpeg-[a-zA-Z0-9_-]+\.txt$') then
          raise Exception.Create('Unexpected FFmpeg file: ' + Entry);
        Inc(Bytes, Zip.FileInfo[I].UncompressedSize);
        if Bytes > 260 * 1024 * 1024 then raise Exception.Create('Package is too large.');
        Zip.Extract(I, Path, True);
      end;
    finally Zip.Free; end;
    if Plugins then
    begin
      if not TDirectory.Exists(TPath.Combine(Path, 'codec')) or
         not TDirectory.Exists(TPath.Combine(Path, 'audio_output')) or
         not TDirectory.Exists(TPath.Combine(Path, 'video_output')) then
        raise Exception.Create('The plugin package is incomplete.');
      TFile.WriteAllText(TPath.Combine(Path, '.release-digest'), Digest);
      if TDirectory.Exists(Target) then
        raise Exception.Create('A plugin update is already staged. Restart the player first.');
      TDirectory.Move(Path, Target);
      Result := Translate('Ready after restart');
    end
    else
    begin
      if not HasEncoder then raise Exception.Create('FFmpeg executable is missing.');
      TDirectory.CreateDirectory(Target);
      for var FileName in TDirectory.GetFiles(Path) do
        if not MoveFileEx(PChar(FileName), PChar(TPath.Combine(Target, TPath.GetFileName(FileName))),
          MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
      TFile.WriteAllText(TPath.Combine(Target, '.ffmpeg-release-digest'), Digest);
      Result := Translate('Installed');
    end;
  finally
    TDirectory.Delete(Stage, True);
  end;
end;

function DownloadFullPlaybackPlugins(const Progress: TProc<string, Integer>): string;
begin
  var Client := THTTPClient.Create;
  try
    Client.UserAgent := 'VLCModern';
    Client.ConnectionTimeout := 10000;
    Client.ResponseTimeout := 30000;
    var Response := Client.Get(ReleaseAPI);
    if Response.StatusCode <> 200 then raise Exception.Create('GitHub is currently unavailable.');
    var Catalog := TJSONObject.ParseJSONValue(Response.ContentAsString);
    try
      if not (Catalog is TJSONObject) then raise Exception.Create('Invalid release information.');
      var Assets := TJSONObject(Catalog).GetValue<TJSONArray>('assets');
      if Assets = nil then raise Exception.Create('The release contains no packages.');
      Result := StageComponent(Client, Assets, True,
        procedure(const Message: string; Percent: Integer)
        begin if Assigned(Progress) then Progress(Message, Percent); end);
    finally Catalog.Free; end;
  finally Client.Free; end;
end;

function FullPlaybackPluginsInstalled: Boolean;
begin
  Result := HasFullPlaybackPlugins;
end;

function InstallJavaScriptRuntime(Client: THTTPClient; const Progress: TComponentProgress): string;
var ResolverPath, JavaScriptPath, ErrorText: string;
begin
  // Both the resolver and its small JavaScript engine follow the same pinned
  // OS/CPU policy as playback. In particular, Node 24 is never installed on Win7.
  if not EnsurePlatformRuntime(nil,
    procedure(const MessageText: string; Percent: Integer)
    begin if Assigned(Progress) then Progress(MessageText, Percent); end,
    ResolverPath, JavaScriptPath, ErrorText) then
    raise Exception.Create(ErrorText);
  Result := Translate('Installed');
end;

function YouTubeComponentsSupported: Boolean;
var Resolver, JavaScript: TPlatformRuntimeAsset; ErrorText: string;
begin Result := SelectedPlatformAssets(Resolver, JavaScript, ErrorText); end;

type
  TComponentIconKind = (cikPlayback, cikEncoder, cikJavaScript);

  TComponentIcon = class(TGraphicControl)
  public
    Kind: TComponentIconKind;
  protected
    procedure Paint; override;
  end;

  TComponentSwitch = class(TPlayerCheckBox)
  protected
    procedure Paint; override;
  end;

  TComponentTags = class(TGraphicControl)
  private
    FTags: TArray<string>;
    FInstalled: Boolean;
  protected
    procedure Paint; override;
  public
    procedure UpdateTags(const Version, Detail: string; Installed: Boolean);
  end;

  TComponentsDialog = class(TForm)
  private
    Plugins, Encoder, JavaScript: TPlayerCheckBox;
    Status: TLabel;
    PluginInfo, EncoderInfo, JavaScriptInfo: TComponentTags;
    ProgressBar: TPlayerProgress;
    SyncButton, CloseButton, RepairButton, RollbackButton: TPlayerTextButton;
    Busy: Boolean;
    procedure RefreshVersions;
    procedure PostProgress(const Component, Message: string; Percent: Integer);
    procedure Sync(Sender: TObject);
    procedure MaintainYouTube(Sender: TObject);
    procedure CanCloseDialog(Sender: TObject; var CanClose: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
  end;

procedure TComponentTags.UpdateTags(const Version, Detail: string; Installed: Boolean);
begin
  FInstalled := Installed;
  var State := Translate('Not installed');
  if Installed then State := Translate('Installed');
  FTags := [Version, State, Detail];
  Invalidate;
end;

procedure TComponentTags.Paint;
begin
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := 8;
  var RTL := PlayerIsArabic;
  var CursorX := 0;
  if RTL then CursorX := Width;
  var Padding := MulDiv(8, CurrentPPI, 96);
  var Gap := MulDiv(6, CurrentPPI, 96);
  var Flags: Cardinal := DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
  if RTL then Flags := Flags or DT_RTLREADING;
  for var I := 0 to High(FTags) do
  begin
    var Value := FTags[I];
    if Value = '' then Continue;
    var W := Canvas.TextWidth(Value) + Padding * 2;
    if RTL then W := Min(W, CursorX)
    else W := Min(W, Width - CursorX);
    if W <= Padding * 2 then Break;
    var X := CursorX;
    if RTL then Dec(X, W);
    var R := Rect(X, 1, X + W, Height - 1);
    Canvas.Brush.Color := DP_COLOR_SURFACE;
    Canvas.Font.Color := DP_COLOR_TEXT;
    if I = 1 then
    begin
      if FInstalled then
      begin
        Canvas.Brush.Color := RGB(23, 55, 42);
        Canvas.Font.Color := RGB(159, 229, 178);
        if PlayerLightTheme then
        begin
          Canvas.Brush.Color := RGB(225, 246, 232);
          Canvas.Font.Color := RGB(20, 99, 53);
        end;
      end
      else
      begin
        Canvas.Brush.Color := RGB(66, 36, 41);
        Canvas.Font.Color := RGB(255, 183, 188);
        if PlayerLightTheme then
        begin
          Canvas.Brush.Color := RGB(255, 231, 233);
          Canvas.Font.Color := RGB(151, 38, 50);
        end;
      end;
    end;
    Canvas.Pen.Color := Canvas.Brush.Color;
    Canvas.RoundRect(R.Left, R.Top, R.Right, R.Bottom, Padding, Padding);
    InflateRect(R, -Padding div 2, 0);
    SetBkMode(Canvas.Handle, TRANSPARENT);
    DrawText(Canvas.Handle, PChar(Value), Length(Value), R, Flags);
    if RTL then Dec(CursorX, W + Gap)
    else Inc(CursorX, W + Gap);
  end;
end;

procedure TComponentIcon.Paint;
const
  Glyphs: array[TComponentIconKind] of Char = (#$E768, #$E714, #$E943);
begin
  var R := ClientRect;
  Canvas.Pen.Color := DP_COLOR_BORDER;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.RoundRect(0, 0, R.Right, R.Bottom, 12, 12);
  Canvas.Font.Name := 'Segoe MDL2 Assets';
  Canvas.Font.Size := 15;
  Canvas.Font.Color := DP_COLOR_ACCENT;
  SetBkMode(Canvas.Handle, TRANSPARENT);
  var Glyph := Glyphs[Kind];
  DrawText(Canvas.Handle, @Glyph, 1, R, DT_CENTER or DT_VCENTER or DT_SINGLELINE);
end;

procedure TComponentSwitch.Paint;
begin
  Canvas.Brush.Color := TModernCardPanel(Parent).CardColor;
  Canvas.FillRect(ClientRect);
  var G := TGPGraphics.Create(Canvas.Handle);
  var Track := TGPGraphicsPath.Create;
  var TrackColor := DP_COLOR_SURFACE;
  var BorderColor := DP_COLOR_SCROLL;
  var ThumbColor := DP_COLOR_MUTED;
  if Checked and Enabled then
  begin
    TrackColor := DP_COLOR_ACCENT;
    BorderColor := DP_COLOR_ACCENT;
    ThumbColor := DP_COLOR_BG;
  end
  else if Enabled then ThumbColor := DP_COLOR_TEXT;
  if Focused and not (Checked and Enabled) then BorderColor := $00808080;
  var Brush := TGPSolidBrush.Create(MakeGDIColor(TrackColor));
  var Pen := TGPPen.Create(MakeGDIColor(BorderColor), 1.2);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias);
    G.ScaleTransform(Width / 48, Height / 26);
    Track.AddArc(1, 1, 24, 24, 90, 180);
    Track.AddArc(23, 1, 24, 24, 270, 180);
    Track.CloseFigure;
    G.FillPath(Brush, Track);
    G.DrawPath(Pen, Track);
    Brush.SetColor(MakeGDIColor(ThumbColor));
    var ThumbX := 5;
    if Checked xor (BiDiMode <> bdLeftToRight) then ThumbX := 27;
    G.FillEllipse(Brush, ThumbX, 5, 16, 16);
  finally
    Pen.Free;
    Brush.Free;
    Track.Free;
    G.Free;
  end;
end;

constructor TComponentsDialog.Create(AOwner: TComponent);
  function AddLabel(const Text: string; X, Y, W, H: Integer; Host: TWinControl): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Host;
    Result.AutoSize := False;
    Result.WordWrap := True;
    Result.SetBounds(X, Y, W, H);
    Result.Caption := Text;
    if PlayerIsArabic then Result.Alignment := taRightJustify;
  end;

  function AddChoice(const Text, Description: string; Y: Integer;
    Checked: Boolean; Kind: TComponentIconKind; out VersionLabel: TComponentTags): TPlayerCheckBox;
  begin
    var Card := TModernCardPanel.Create(Self);
    Card.Parent := Self;
    Card.SetBounds(24, Y, 632, 106);
    Card.CardColor := DP_COLOR_ELEVATED;
    Card.BorderColor := DP_COLOR_BORDER;
    Card.CornerRadius := 14;
    var Icon := TComponentIcon.Create(Self);
    Icon.Parent := Card;
    Icon.Kind := Kind;
    Icon.SetBounds(16, 31, 44, 44);
    var Title := AddLabel(Text, 74, 10, 482, 24, Card);
    Title.Font.Style := [fsBold];
    Result := TComponentSwitch.Create(Self);
    Result.Parent := Card;
    Result.SetBounds(568, 40, 48, 26);
    Result.Caption := Text;
    Result.Hint := Text;
    Result.ShowHint := True;
    Result.Checked := Checked;
    Title.FocusControl := Result;
    AddLabel(Description, 74, 35, 482, 42, Card);
    VersionLabel := TComponentTags.Create(Self);
    VersionLabel.Parent := Card;
    VersionLabel.SetBounds(74, 78, 482, 24);
  end;

  function AddButton(const Text: string; Index: Integer): TPlayerTextButton;
  begin
    Result := TPlayerTextButton.Create(Self);
    Result.Parent := Self;
    var ButtonWidth := MulDiv(96, CurrentPPI, 96);
    var ButtonHeight := MulDiv(32, CurrentPPI, 96);
    var Gap := MulDiv(12, CurrentPPI, 96);
    if (AOwner <> nil) and (AOwner.FindComponent('btnSave') is TPlayerTextButton) then
    begin
      var Reference := TPlayerTextButton(AOwner.FindComponent('btnSave'));
      Result.Font.Assign(Reference.Font);
      Result.CornerRadius := Reference.CornerRadius;
      ButtonWidth := MulDiv(Reference.Width, CurrentPPI, Reference.CurrentPPI);
      ButtonHeight := MulDiv(Reference.Height, CurrentPPI, Reference.CurrentPPI);
    end;
    Result.SetBounds(ClientWidth - 24 - ButtonWidth - Index * (ButtonWidth + Gap),
      456, ButtonWidth, ButtonHeight);
    Result.Caption := Text;
  end;
begin
  inherited CreateNew(AOwner);
  Caption := 'Playback Components';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  ClientWidth := 680;
  ClientHeight := 510;
  var Intro := AddLabel('Select components to install or synchronize from VLC Modern on GitHub.',
    24, 16, 632, 24, Self);
  Plugins := AddChoice('LibVLC playback plugins',
    'Adds the complete LibVLC playback and streaming plugin set.',
    46, not HasFullPlaybackPlugins, cikPlayback, PluginInfo);
  Encoder := AddChoice('FFmpeg (64-bit Windows)',
    'Enables precise MP4 clipping with frame-accurate start positions.',
    162, False, cikEncoder, EncoderInfo);
  JavaScript := AddChoice('YouTube playback components',
    'Optional, verified components selected for this Windows version. No system installation.',
    278, False, cikJavaScript, JavaScriptInfo);
  JavaScript.Enabled := YouTubeComponentsSupported;
  Encoder.Enabled := TOSVersion.Architecture = arIntelX64;
  Status := AddLabel('', 24, 395, 632, 34, Self);
  ProgressBar := TPlayerProgress.Create(Self);
  ProgressBar.Parent := Self;
  ProgressBar.SetBounds(24, 432, 632, 8);
  ProgressBar.Max := 100;
  ProgressBar.Visible := False;
  CloseButton := AddButton('Close', 0);
  CloseButton.Cancel := True;
  CloseButton.ModalResult := mrCancel;
  SyncButton := AddButton('Synchronize', 1);
  SyncButton.IsAccent := True;
  SyncButton.OnClick := Sync;
  SyncButton.Hint := 'Hold Shift to import a verified offline YouTube component folder.';
  SyncButton.ShowHint := True;
  RepairButton := AddButton('Repair YouTube', 2);
  RepairButton.OnClick := MaintainYouTube;
  RepairButton.Hint := 'Stage and verify the approved components, then activate the complete pair.';
  RepairButton.ShowHint := True;
  RollbackButton := AddButton('Roll back', 3);
  RollbackButton.OnClick := MaintainYouTube;
  RollbackButton.Hint := 'Restore the previous verified YouTube component pair if it matches the approved pins.';
  RollbackButton.ShowHint := True;
  OnCloseQuery := CanCloseDialog;
  ApplyPlayerAppearance(Self, True);
  Intro.Font.Color := DP_COLOR_MUTED;
  RefreshVersions;
end;

procedure TComponentsDialog.RefreshVersions;
begin
  var Engine := 'LibVLC';
  if IsLibVLCLoaded and Assigned(libvlc_get_version) then
  begin
    var Match := TRegEx.Match(string(libvlc_get_version()), '^[0-9]+(?:\.[0-9]+)+');
    if Match.Success then Engine := Engine + ' ' + Match.Value;
  end;
  var PluginDetail := '';
  if HasFullPlaybackPlugins then
    PluginDetail := Translate('Revision') + ' ' + RevisionText(ComponentPath('plugins\.release-digest'))
  else if PlaybackPluginsInstalled then
    PluginDetail := Translate('Starter plugins installed. Full pack available.');
  if TDirectory.Exists(AppPath('plugins.pending')) then
    PluginDetail := Translate('Restart required');
  PluginInfo.UpdateTags(Engine, PluginDetail, HasFullPlaybackPlugins or PlaybackPluginsInstalled);
  if TFile.Exists(ComponentPath('tools\ffmpeg.exe')) then
  begin
    var Version := 'FFmpeg';
    var EncoderDirectory := TPath.GetDirectoryName(ComponentPath('tools\ffmpeg.exe'));
    var Notice := TPath.Combine(EncoderDirectory, 'FFmpeg-NOTICE.txt');
    if TFile.Exists(Notice) then
    begin
      var Match := TRegEx.Match(TFile.ReadAllText(Notice), '^FFmpeg [0-9]+(?:\.[0-9]+)+');
      if Match.Success then Version := Match.Value;
    end;
    EncoderInfo.UpdateTags(Version, Translate('Revision') + ' ' +
      RevisionText(TPath.Combine(EncoderDirectory, '.ffmpeg-release-digest')), True);
  end
  else EncoderInfo.UpdateTags('FFmpeg', '', False);
  JavaScriptInfo.UpdateTags('yt-dlp + QuickJS-NG', PlatformRuntimeDescription,
    PlatformRuntimeInstalled);
  RepairButton.Enabled := not Busy and YouTubeComponentsSupported;
  RollbackButton.Enabled := not Busy and PlatformRuntimeRollbackAvailable;
end;

procedure TComponentsDialog.PostProgress(const Component, Message: string; Percent: Integer);
begin
  TThread.Queue(nil, TThreadProcedure(
    procedure
    begin
      Status.Caption := Translate(Component) + '  |  ' + Translate(Message) + '  ' + IntToStr(Percent) + '%';
      ProgressBar.Position := Percent;
    end));
end;

procedure TComponentsDialog.CanCloseDialog(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not Busy;
end;

procedure TComponentsDialog.Sync(Sender: TObject);
begin
  if Busy then Exit;
  var WantPlugins := Plugins.Checked;
  var WantEncoder := Encoder.Checked and Encoder.Enabled;
  var WantJavaScript := JavaScript.Checked and JavaScript.Enabled;
  var OfflineFolder := '';
  if WantJavaScript and (GetKeyState(VK_SHIFT) < 0) then
  begin
    if not SelectDirectory('Choose the extracted offline YouTube component folder', '', OfflineFolder) then Exit;
    WantPlugins := False; WantEncoder := False;
  end;
  if not WantPlugins and not WantEncoder and not WantJavaScript then
  begin
    Status.Caption := Translate('Select at least one component.');
    Exit;
  end;
  Busy := True;
  Plugins.Enabled := False;
  Encoder.Enabled := False;
  JavaScript.Enabled := False;
  SyncButton.Enabled := False;
  RepairButton.Enabled := False;
  RollbackButton.Enabled := False;
  CloseButton.Enabled := False;
  ProgressBar.Position := 0;
  ProgressBar.Visible := True;
  Status.Caption := Translate('Checking GitHub for component updates...');
  TThread.CreateAnonymousThread(
    procedure
    var Client: THTTPClient; Response: IHTTPResponse; Catalog: TJSONValue;
        ResultText: string;
    begin
      Client := THTTPClient.Create;
      try
        try
          Client.UserAgent := 'VLCModern';
          Client.ConnectionTimeout := 10000;
          Client.ResponseTimeout := 30000;
          if WantPlugins or WantEncoder then
          begin
            Response := Client.Get(ReleaseAPI);
            if Response.StatusCode <> 200 then raise Exception.Create('GitHub is currently unavailable.');
            Catalog := TJSONObject.ParseJSONValue(Response.ContentAsString);
            try
              if not (Catalog is TJSONObject) then raise Exception.Create('Invalid release information.');
              var Assets := TJSONObject(Catalog).GetValue<TJSONArray>('assets');
              if Assets = nil then raise Exception.Create('The release contains no packages.');
              ResultText := '';
              if WantPlugins then
                ResultText := 'LibVLC: ' + StageComponent(Client, Assets, True,
                  procedure(const Message: string; Percent: Integer)
                  begin PostProgress('LibVLC plugins', Message, Percent); end);
              if WantEncoder then
              begin
                if ResultText <> '' then ResultText := ResultText + sLineBreak;
                ResultText := ResultText + 'FFmpeg: ' + StageComponent(Client, Assets, False,
                  procedure(const Message: string; Percent: Integer)
                  begin PostProgress('FFmpeg', Message, Percent); end);
              end;
            finally Catalog.Free; end;
          end;
          if WantJavaScript then
          begin
            if ResultText <> '' then ResultText := ResultText + sLineBreak;
            if OfflineFolder <> '' then
            begin
              var ImportError := '';
              if not ImportPlatformRuntimeFolder(OfflineFolder, nil,
                procedure(const Message: string; Percent: Integer)
                begin PostProgress('YouTube', Message, Percent); end, ImportError) then
                raise Exception.Create(ImportError);
              ResultText := ResultText + 'YouTube: ' + Translate('Installed');
            end
            else
              ResultText := ResultText + 'YouTube: ' + InstallJavaScriptRuntime(Client,
                procedure(const Message: string; Percent: Integer)
                begin PostProgress('YouTube', Message, Percent); end);
          end;
        except
          on E: Exception do ResultText := LocalizeExceptionText(E);
        end;
      finally Client.Free; end;
      TThread.Queue(nil, TThreadProcedure(
        procedure
        begin
          RefreshVersions;
          ProgressBar.Position := 0;
          ProgressBar.Visible := False;
          Status.Caption := ResultText;
          Busy := False;
          Plugins.Enabled := True;
          Encoder.Enabled := TOSVersion.Architecture = arIntelX64;
          JavaScript.Enabled := YouTubeComponentsSupported;
          SyncButton.Enabled := True;
          CloseButton.Enabled := True;
          RepairButton.Enabled := YouTubeComponentsSupported;
          RollbackButton.Enabled := PlatformRuntimeRollbackAvailable;
        end));
    end).Start;
end;

procedure TComponentsDialog.MaintainYouTube(Sender: TObject);
begin
  if Busy then Exit;
  var WantRollback := Sender = RollbackButton;
  Busy := True;
  Plugins.Enabled := False; Encoder.Enabled := False; JavaScript.Enabled := False;
  SyncButton.Enabled := False; CloseButton.Enabled := False;
  RepairButton.Enabled := False; RollbackButton.Enabled := False;
  ProgressBar.Position := 0; ProgressBar.Visible := True;
  Status.Caption := 'Verifying the approved YouTube components...';
  TThread.CreateAnonymousThread(
    procedure
    begin
      var ErrorText := ''; var Success := False; var ResultText := '';
      try
        if WantRollback then Success := RollbackPlatformRuntime(nil, ErrorText)
        else Success := RepairPlatformRuntime(nil,
          procedure(const MessageText: string; Percent: Integer)
          begin PostProgress('YouTube', MessageText, Percent); end, ErrorText);
        if Success then
        begin
          if WantRollback then ResultText := 'The previous verified YouTube component pair is active.'
          else ResultText := 'The approved YouTube components are verified and ready. A verified rollback copy is retained when available.';
        end
        else ResultText := ErrorText;
      except on E: Exception do ResultText := E.Message; end;
      TThread.Queue(nil, TThreadProcedure(
        procedure
        begin
          Busy := False;
          RefreshVersions;
          ProgressBar.Visible := False; Status.Caption := ResultText;
          Plugins.Enabled := True;
          Encoder.Enabled := TOSVersion.Architecture = arIntelX64;
          JavaScript.Enabled := YouTubeComponentsSupported;
          SyncButton.Enabled := True; CloseButton.Enabled := True;
        end));
    end).Start;
end;

procedure SetRuntimeComponentsManager(const Handler:TProc);
begin RuntimeComponentsManager:=Handler;end;

procedure ShowRuntimeComponents(Owner:TForm);
begin
  var Handler:=RuntimeComponentsManager;
  if Assigned(Handler) then Handler()
  else PlayerMessage('The approved optional-component manager is not available yet. Try again after player startup.');
  // The old standalone encoder/plugins dialog is deliberately not instantiated:
  // it cannot install the matching approved FFmpeg/ffprobe or LibVLC bundle.
end;

end.
