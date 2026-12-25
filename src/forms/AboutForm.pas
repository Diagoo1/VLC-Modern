unit AboutForm;

interface

uses PlayerChrome, System.Classes, Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Winapi.Messages, Vcl.ExtCtrls, System.Types, System.Threading, CurvedControls, PremiumParts;

type
  TFrmAbout = class(TPlayerWindow)
    procedure FormCreate(Sender: TObject);
  private
    FUpdate: IFuture<string>;
    FUpdateHost: TForm;
    FUpdateTimer: TTimer;
    FUpdateButton: TPlayerTextButton;
    FUpdateStatus: TLabel;
    FUpdateBar: TUpdateBar;
    FStatusRest: TRect; // the status on its own, without the bar under it
    FUpdateProgressFrame: TControl;
    FUpdateFile, FUpdateTag: string;
    FUpdateBytes: Int64;
    FUpdateProgress: TArray<Integer>;
    FPortableUpdate: Boolean;
    procedure ShowDownload;
    procedure StartUpdateDownload(const URL, Digest: string);
    procedure StartPortableUpdate(const URL: string; Size: Int64);
    procedure CanCloseDuringUpdate(Sender: TObject; var CanClose: Boolean);
    procedure CloseOnEscape(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DragSurface(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure CheckUpdate(Sender: TObject);
    procedure UpdateFinished(Sender: TObject);
    procedure OpenLink(Sender: TObject);
    procedure OpenShortcuts(Sender: TObject);
    procedure CMShowingChanged(var Message: TMessage); message CM_SHOWINGCHANGED;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  public
    procedure BeginUpdateCheck;
    procedure AttachUpdateControls(Host: TForm; Button: TPlayerTextButton;
      Status: TLabel; Bar: TUpdateBar; ProgressFrame: TControl);
  end;

procedure StartScheduledUpdateChecks(Owner: TForm);
function RunningVersionTag: string;
// Full or Lite for the copy Setup installed, else nothing.
function InstalledEdition: string;

implementation

uses Winapi.Windows, Winapi.ShellAPI, Winapi.ActiveX, Winapi.GDIPAPI, Winapi.GDIPOBJ,
  System.SysUtils, System.JSON, System.Net.HttpClient, System.Hash,
  System.IOUtils, System.Win.Registry, System.SyncObjs, Vcl.Graphics,
  System.Math, IconSets, LibVLC, PlayerDialogs, MainForm, PlayerLanguage, SettingsStore, System.DateUtils, PortableUpdate;

{$R *.dfm}

procedure TFrmAbout.CreateParams(var Params: TCreateParams);
begin
  inherited;
  // Not composited: such a window comes up black and is filled in afterwards.
  Params.Style := Params.Style or WS_CLIPCHILDREN;
end;

// Drawn in the same breath as it appears, not when its turn comes.
procedure TFrmAbout.CMShowingChanged(var Message: TMessage);
begin
  inherited;
  if Showing then RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
end;

const
  Links: array[0..4] of string = (
    'https://github.com/Diagoo1/VLC-Modern',
    'https://github.com/Diagoo1',
    'https://paypal.me/Diagoo1',
    'mailto:tarek.sadek44@gmail.com',
    'https://github.com/Diagoo1/VLC-Modern/issues/new');

type
  // The whole page in one drawing: the banner, the developer, the updates.
  // Only what can be pressed is a control of its own.
  TAboutSheet = class(TCustomControl)
  private
    FBanner, FPortrait: TGPBitmap;
    FReady: TRect;
    function S(Value: Single): Single;
    function Place(X, Y, W, H: Single): TRect;
    procedure PrepareBanner(const R: TRect);
    procedure PreparePortrait(Side: Integer);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
  public
    Version, Engine: string;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Prepare; // the pictures, before the window is on the screen
  end;

const
  SheetWidth = 608; SheetHeight = 470;
  Edge = 14; // the window itself adds 6
  BannerTop = 6; BannerHeight = 164;
  DeveloperTop = 182; DeveloperHeight = 126;
  TilesTop = 320; TilesHeight = 76;
  UpdateTop = 408; UpdateHeight = 56;

constructor TAboutSheet.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
end;

destructor TAboutSheet.Destroy;
begin
  FBanner.Free;
  FPortrait.Free;
  inherited;
end;

procedure TAboutSheet.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

function TAboutSheet.S(Value: Single): Single;
begin Result := Value * CurrentPPI / 96; end;

// Design units to pixels, mirrored for a right-to-left language.
function TAboutSheet.Place(X, Y, W, H: Single): TRect;
begin
  if PlayerIsArabic then X := SheetWidth - X - W;
  Result := Rect(Round(S(X)), Round(S(Y)), Round(S(X + W)), Round(S(Y + H)));
end;

procedure TAboutSheet.PrepareBanner(const R: TRect);
begin
  FReady := R;
  FreeAndNil(FBanner);
  FBanner := RaysBanner(R.Width, R.Height, CurrentPPI, PlayerIsArabic);
  var G := TGPGraphics.Create(FBanner);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    // The icon stands in its own light.
    var Icon := Place(26, 38, 88, 88);
    Icon.Offset(-R.Left, 0);
    var Glow := TGPGraphicsPath.Create;
    try
      var Wide: Single := S(150);
      Glow.AddEllipse((Icon.Left + Icon.Right) / 2 - Wide / 2, (Icon.Top + Icon.Bottom) / 2 - Wide / 2, Wide, Wide);
      var Light := TGPPathGradientBrush.Create(Glow);
      try
        Light.SetCenterColor(MakeColor(120, 40, 150, 255));
        var Around: TGPColor := MakeColor(0, 40, 150, 255);
        var Count := 1;
        Light.SetSurroundColors(@Around, Count);
        G.FillPath(Light, Glow);
      finally Light.Free; end;
    finally Glow.Free; end;
    var Emblem := ResourcePicture('APP_ICON_PNG');
    try G.DrawImage(Emblem, Icon.Left, Icon.Top, Icon.Width, Icon.Height); finally Emblem.Free; end;
  finally G.Free; end;
end;

procedure TAboutSheet.PreparePortrait(Side: Integer);
begin
  FreeAndNil(FPortrait);
  FPortrait := TGPBitmap.Create(Side, Side, PixelFormat32bppPARGB);
  var G := TGPGraphics.Create(FPortrait);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    var Ring := TGPLinearGradientBrush.Create(MakeRect(0, 0, Side, Side),
      MakeColor(255, 96, 205, 255), MakeColor(255, 24, 84, 190), LinearGradientModeForwardDiagonal);
    try G.FillEllipse(Ring, 0, 0, Side, Side); finally Ring.Free; end;
    var Rim: Single := S(2.5);
    var Gap: Single := S(5);
    var Ground := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ELEVATED));
    try G.FillEllipse(Ground, Rim, Rim, Side - 2 * Rim, Side - 2 * Rim); finally Ground.Free; end;
    var Inner := Round(Side - 2 * Gap);
    var Face := TGPBitmap.Create(Inner, Inner, PixelFormat32bppPARGB);
    try
      var Pen := TGPGraphics.Create(Face);
      try
        Pen.SetInterpolationMode(InterpolationModeHighQualityBicubic);
        var Photo := ResourcePicture('DEV_AVATAR');
        try Pen.DrawImage(Photo, 0, 0, Inner, Inner); finally Photo.Free; end;
      finally Pen.Free; end;
      var Brush := TGPTextureBrush.Create(Face);
      try
        Brush.TranslateTransform(Gap, Gap);
        G.FillEllipse(Brush, Gap, Gap, Inner, Inner);
      finally Brush.Free; end;
    finally Face.Free; end;
  finally G.Free; end;
end;

procedure TAboutSheet.Prepare;
begin
  var Banner := Place(Edge, BannerTop, SheetWidth - 2 * Edge, BannerHeight);
  if (FBanner = nil) or (FReady <> Banner) then PrepareBanner(Banner);
  var Face := Place(Edge + 20, DeveloperTop + 17, 92, 92);
  if (FPortrait = nil) or (Integer(FPortrait.GetWidth) <> Face.Width) then PreparePortrait(Face.Width);
end;

procedure TAboutSheet.Paint;
var
  Near: Cardinal;

  // A small rounded label; the next one starts where this one ends.
  procedure Chip(const Text: string; var X: Single; Accent: Boolean);
  begin
    if Text = '' then Exit;
    Canvas.Font.Name := PlayerUIFont;
    Canvas.Font.Size := 9;
    Canvas.Font.Style := [fsBold];
    var Wide: Single := Canvas.TextWidth(Text) * 96 / CurrentPPI + 22;
    var R := Place(X, BannerTop + 114, Wide, 24);
    var G := SmoothGraphics(Canvas.Handle);
    try
      if Accent then FillRound(G, R, R.Height / 2 - 0.5, MakeColor(255, 96, 205, 255), 0)
      else FillRound(G, R, R.Height / 2 - 0.5, MakeColor(34, 255, 255, 255), MakeColor(40, 255, 255, 255));
    finally G.Free; end;
    DrawWords(Canvas, Text, R, 9, IfThen(Accent, $00301A06, $00F4ECE4), DT_CENTER, True, True);
    X := X + Wide + 8;
  end;

begin
  Near := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  Canvas.Font.Assign(Font);
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);

  var Banner := Place(Edge, BannerTop, SheetWidth - 2 * Edge, BannerHeight);
  Prepare;
  var Developer := Place(Edge, DeveloperTop, SheetWidth - 2 * Edge, DeveloperHeight);
  var Face := Place(Edge + 20, DeveloperTop + 17, 92, 92);
  var G := SmoothGraphics(Canvas.Handle);
  try
    G.DrawImage(FBanner, Banner.Left, Banner.Top, Banner.Width, Banner.Height);
    FillRound(G, Developer, S(14), MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
    G.DrawImage(FPortrait, Face.Left, Face.Top, Face.Width, Face.Height);
    FillRound(G, Place(Edge, UpdateTop, SheetWidth - 2 * Edge, UpdateHeight), S(14),
      MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
    var Mark := Place(Edge + 16, UpdateTop + 17, 22, 22);
    DrawUiGlyph(G, ugUpdate, (Mark.Left + Mark.Right) / 2, (Mark.Top + Mark.Bottom) / 2, S(21), MakeGDIColor(DP_COLOR_ACCENT));
  finally G.Free; end;

  DrawWords(Canvas, 'VLC Modern', Place(132, BannerTop + 24, 420, 44), 25, clWhite, Near, True, True);
  DrawWords(Canvas, Translate('Windows media player powered by LibVLC'), Place(133, BannerTop + 70, 430, 26), 10, $00EAD9C8, Near);
  var X: Single := 133;
  Chip(Version, X, True);
  Chip(Engine, X, False);
  Chip('Windows 7 ' + #$2013 + ' 11', X, False);

  DrawWords(Canvas, Translate('DESIGN & DEVELOPMENT'), Place(148, DeveloperTop + 20, 260, 20), 8, DP_COLOR_ACCENT, Near, True);
  DrawWords(Canvas, 'Tarek Sadek', Place(147, DeveloperTop + 40, 260, 38), 20, DP_COLOR_TEXT, Near, True, True);
  DrawWords(Canvas, '@Diagoo1', Place(148, DeveloperTop + 80, 260, 22), 10, DP_COLOR_MUTED, Near, False, True);
end;

// Where releases are listed and kept. Test builds only: VLCQA_UPDATE_HOST names a
// local server that stands in for both.
function UpdateAddress(const Address: string): string;
begin
  Result := Address;
  {$IFDEF QA_HOOK}
  var Local := GetEnvironmentVariable('VLCQA_UPDATE_HOST');
  if Local <> '' then
    Result := Local + Copy(Address, Pos('/', Address, 9), MaxInt);
  {$ENDIF}
end;

function FetchLatestRelease: IFuture<string>;
begin
  Result := TTask.Future<string>(
    function: string
    var
      Client: THTTPClient;
      Response: IHTTPResponse;
    begin
      Result := '';
      try
        Client := THTTPClient.Create;
        try
          Client.ConnectionTimeout := 5000;
          Client.ResponseTimeout := 5000;
          Client.UserAgent := 'VLC-Modern';
          Response := Client.Get(UpdateAddress('https://api.github.com/repos/Diagoo1/VLC-Modern/releases/latest'));
          if Response.StatusCode = 200 then Result := Response.ContentAsString;
        finally
          Client.Free;
        end;
      except
        Result := '';
      end;
    end);
end;

procedure TFrmAbout.CheckUpdate(Sender: TObject);
begin
  if FUpdate <> nil then Exit;
  FUpdateButton.Enabled := False;
  {$IFDEF QA_HOOK}
  // The bar of a download that stands still at this percentage.
  if GetEnvironmentVariable('VLCQA_UPDATE_BAR') <> '' then
  begin
    FUpdateTag := 'v1.1.1';
    FUpdateProgress := [StrToIntDef(GetEnvironmentVariable('VLCQA_UPDATE_BAR'), 0)];
    ShowDownload;
    FUpdate := TTask.Future<string>(function: string begin Sleep(60000); Result := ''; end);
    FUpdateTimer.Enabled := True;
    Exit;
  end;
  {$ENDIF}
  FUpdateStatus.Caption := Translate('Checking GitHub for updates...');
  FUpdate := FetchLatestRelease;
  FUpdateTimer.Enabled := True;
end;

procedure TFrmAbout.AttachUpdateControls(Host: TForm; Button: TPlayerTextButton;
  Status: TLabel; Bar: TUpdateBar; ProgressFrame: TControl);
begin
  FUpdateHost := Host;
  FUpdateButton := Button;
  FUpdateStatus := Status;
  FUpdateBar := Bar;
  FUpdateProgressFrame := ProgressFrame;
  Button.OnClick := CheckUpdate;
  Host.OnCloseQuery := CanCloseDuringUpdate;
end;

procedure TFrmAbout.BeginUpdateCheck;
begin
  CheckUpdate(nil);
end;

function RunningVersionTag: string;
var
  Size, Ignored, InfoSize: DWORD;
  Data: TBytes;
  Info: PVSFixedFileInfo;
  FileName: string;
begin
  Result := '';
  FileName := Application.ExeName;
  Size := GetFileVersionInfoSize(PChar(FileName), Ignored);
  if Size = 0 then Exit;
  SetLength(Data, Size);
  if not GetFileVersionInfo(PChar(FileName), 0, Size, @Data[0]) then Exit;
  if not VerQueryValue(@Data[0], '\', Pointer(Info), InfoSize) then Exit;
  if (InfoSize < SizeOf(TVSFixedFileInfo)) or (Info.dwSignature <> $FEEF04BD) then Exit;
  Result := Format('v%d.%d.%d', [HiWord(Info.dwFileVersionMS),
    LoWord(Info.dwFileVersionMS), HiWord(Info.dwFileVersionLS)]);
end;

function ReleaseVersion(const Tag: string; out Version: UInt64): Boolean;
var
  Part: string;
  Parts: TArray<string>;
  Number: Integer;
begin
  Result := False;
  Version := 0;
  if (Tag = '') or (Tag[1] <> 'v') then Exit;
  Parts := Tag.Substring(1).Split(['.']);
  if Length(Parts) <> 3 then Exit;
  for Part in Parts do
  begin
    if not TryStrToInt(Part, Number) or (Number < 0) or (Number > 65535) or
      (IntToStr(Number) <> Part) then Exit;
    Version := (Version shl 16) or UInt64(Number);
  end;
  Result := True;
end;

type
  TUpdateTrayIcon = class(TTrayIcon)
  public
    OnBalloonShown: TNotifyEvent;
  protected
    procedure WindowProc(var Message: TMessage); override;
  end;

  TUpdateSchedule = class(TTimer)
  private
    FRequest: IFuture<string>;
    FStartedCheck: Boolean;
    FTray: TUpdateTrayIcon;
    FPendingTag: string;
    FNextNotice: UInt64;
    procedure NoticeShown(Sender: TObject);
    procedure TryShowNotice;
    procedure Poll(Sender: TObject);
    procedure OpenUpdate(Sender: TObject);
  end;

procedure TUpdateTrayIcon.WindowProc(var Message: TMessage);
begin
  inherited;
  if (Message.Msg = WM_SYSTEM_TRAY_MESSAGE) and
    (Message.LParam = NIN_BALLOONSHOW) and Assigned(OnBalloonShown) then
    OnBalloonShown(Self);
end;

procedure TUpdateSchedule.NoticeShown(Sender: TObject);
begin
  if FPendingTag = '' then Exit;
  var Store := TAppSettings.Create(ExtractFilePath(Application.ExeName) + 'VLCModern.ini');
  try
    Store.WriteString('Updates', 'DisplayedVersion', FPendingTag);
    FPendingTag := '';
  finally
    Store.Free;
  end;
end;

procedure TUpdateSchedule.TryShowNotice;
begin
  if (FPendingTag = '') or (GetTickCount64 < FNextNotice) then Exit;
  FNextNotice := GetTickCount64 + 300000;
  if FTray = nil then
  begin
    FTray := TUpdateTrayIcon.Create(Self);
    FTray.Icon.Assign(Application.Icon);
    FTray.Hint := 'VLC Modern';
    FTray.OnBalloonClick := OpenUpdate;
    FTray.OnBalloonShown := NoticeShown;
  end;
  FTray.BalloonTitle := Translate('Update available');
  FTray.BalloonHint := Format(Translate('VLC Modern %s is available. Click to open the updater.'), [FPendingTag]);
  FTray.Visible := True;
  FTray.ShowBalloonHint;
end;

procedure TUpdateSchedule.OpenUpdate(Sender: TObject);
begin
  NoticeShown(Sender);
  if Owner is TFrmMain then TFrmMain(Owner).ShowUpdatePreferences;
end;

procedure TUpdateSchedule.Poll(Sender: TObject);
begin
  var Store := TAppSettings.Create(ExtractFilePath(Application.ExeName) + 'VLCModern.ini');
  try
    if FRequest <> nil then
    begin
      if FRequest.Status <> TTaskStatus.Completed then Exit;
      var Data := TJSONObject.ParseJSONValue(FRequest.Value);
      FRequest := nil;
      Interval := 60000;
      try
        var Tag: string;
        var Published, Running: UInt64;
        if (Data is TJSONObject) and Data.TryGetValue<string>('tag_name', Tag) and
          ReleaseVersion(Tag, Published) and ReleaseVersion(RunningVersionTag, Running) then
        begin
          Store.WriteDateTime('Updates', 'LastCheck', Now);
          if (Published > Running) and
            (Store.ReadString('Updates', 'DisplayedVersion', '') <> Tag) and
            (Store.ReadInteger('Updates', 'Schedule', 0) <> 4) then
          begin
            FPendingTag := Tag;
            TryShowNotice;
          end;
        end;
      finally
        Data.Free;
      end;
      Exit;
    end;
    var Schedule := Store.ReadInteger('Updates', 'Schedule', 0);
    if Schedule <> 4 then TryShowNotice;
    var Last := Store.ReadDateTime('Updates', 'LastCheck', 0);
    var Due := False;
    case Schedule of
      0: Due := not FStartedCheck;
      1: Due := (Trunc(Last) < Date) and
        (Time >= EncodeTime(Store.ReadInteger('Updates','Hour', 12) mod 24, 0, 0, 0));
      2: Due := (DaysBetween(Now, Last) >= 7) and
        (DayOfWeek(Date) = Store.ReadInteger('Updates','Day', 2)) and
        (Time >= EncodeTime(Store.ReadInteger('Updates','Hour',12) mod 24,0,0,0));
      3: Due := (Trunc(Last) < Trunc(StartOfTheMonth(Date))) and
        (Time >= EncodeTime(Store.ReadInteger('Updates','Hour',12) mod 24,0,0,0));
    end;
    if Due then
    begin
      FStartedCheck := True;
      FRequest := FetchLatestRelease;
      Interval := 200;
    end
    else Interval := 60000;
  finally
    Store.Free;
  end;
end;

procedure StartScheduledUpdateChecks(Owner: TForm);
begin
  var Schedule := TUpdateSchedule.Create(Owner);
  Schedule.Interval := 3500;
  Schedule.OnTimer := Schedule.Poll;
end;

function InstalledEdition: string;
var
  Registry: TRegistry;
  Name, Location: string;
begin
  Result := '';
  {$IFDEF QA_HOOK}
  if GetEnvironmentVariable('VLCQA_EDITION') <> '' then Exit(GetEnvironmentVariable('VLCQA_EDITION'));
  {$ENDIF}
  Registry := TRegistry.Create(KEY_READ or KEY_WOW64_32KEY);
  try
    Registry.RootKey := HKEY_LOCAL_MACHINE;
    if not Registry.OpenKeyReadOnly(
      'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\VLCModern.Win32_is1') then Exit;
    Location := Registry.ReadString('InstallLocation');
    if (Location = '') or not SameFileName(TPath.Combine(Location, 'VLCModern.exe'),
      Application.ExeName) then Exit;
    Name := Registry.ReadString('DisplayName');
    if Name.EndsWith(' (Full)') then Result := 'Full';
    if Name.EndsWith(' (Lite)') then Result := 'Lite';
  finally
    Registry.Free;
  end;
end;

procedure TFrmAbout.CanCloseDuringUpdate(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := FUpdateFile = '';
end;

procedure TFrmAbout.ShowDownload;
begin
  FUpdateBar.Percent := 0;
  FUpdateBar.Visible := True;
  if Assigned(FUpdateProgressFrame) then
  begin
    FUpdateStatus.Caption := Format(Translate('Downloading update %s'), [FUpdateTag]);
    FUpdateProgressFrame.Visible := True;
  end
  else
  begin
    FStatusRest := FUpdateStatus.BoundsRect;
    FUpdateStatus.Height := FUpdateBar.Top - FUpdateStatus.Top;
    FUpdateStatus.Caption := Format(Translate('Downloading update %s' + #$2026 + ' %d%%'), [FUpdateTag, 0]);
  end;
end;

procedure TFrmAbout.StartUpdateDownload(const URL, Digest: string);
var
  DownloadPath: string;
  ExpectedSize: Int64;
  Progress: TArray<Integer>;
  Id: TGUID;
begin
  if CreateGUID(Id) <> S_OK then
  begin
    FUpdateButton.Enabled := True;
    FUpdateStatus.Caption := Translate('Update download failed. Try again.');
    Exit;
  end;
  DownloadPath := TPath.Combine(TPath.GetTempPath, 'VLCModern-' + GUIDToString(Id) + '.exe');
  ExpectedSize := FUpdateBytes;
  SetLength(Progress, 1);
  FUpdateProgress := Progress;
  FUpdateFile := DownloadPath;
  ShowDownload;
  FUpdate := TTask.Future<string>(
    function: string
    var
      Client: THTTPClient;
      Stream: TFileStream;
      Response: IHTTPResponse;
    begin
      Result := '';
      try
        Client := THTTPClient.Create;
        try
          Client.ConnectionTimeout := 10000;
          Client.ResponseTimeout := 30000;
          Client.UserAgent := 'VLC-Modern';
          Client.ReceiveDataCallback :=
            procedure(const Sender: TObject; AContentLength, AReadCount: Int64; var AAbort: Boolean)
            begin
              AAbort := AReadCount > ExpectedSize;
              if not AAbort then
                TInterlocked.Exchange(Progress[0], Integer(AReadCount * 100 div ExpectedSize));
            end;
          Stream := TFileStream.Create(DownloadPath, fmCreate);
          try
            Response := Client.Get(UpdateAddress(URL), Stream);
            if (Response.StatusCode <> 200) or (Stream.Size <> ExpectedSize) then
              raise EInOutError.Create('Unexpected update response');
          finally
            Stream.Free;
          end;
          if not SameText('sha256:' + THashSHA2.GetHashStringFromFile(DownloadPath), Digest) then
            raise EInOutError.Create('Update checksum did not match');
          Result := DownloadPath;
        finally
          Client.Free;
        end;
      except
        System.SysUtils.DeleteFile(DownloadPath);
      end;
    end);
  FUpdateTimer.Enabled := True;
end;

// Unpacked copy: fetch only the changed files of the portable package, verify
// them, swap them in (with rollback), then restart the player.
procedure TFrmAbout.StartPortableUpdate(const URL: string; Size: Int64);
var
  Progress: TArray<Integer>;
  AppDir: string;
begin
  AppDir := ExtractFileDir(Application.ExeName);
  SetLength(Progress, 1);
  FUpdateProgress := Progress;
  FPortableUpdate := True;
  FUpdateFile := Application.ExeName;
  ShowDownload;
  FUpdate := TTask.Future<string>(
    function: string
    begin
      try
        RunPortableUpdate(AppDir, UpdateAddress(URL), Size,
          procedure(Percent: Integer)
          begin
            TInterlocked.Exchange(Progress[0], Percent);
          end);
        Result := 'OK';
      except
        Result := '';
      end;
    end);
  FUpdateTimer.Enabled := True;
end;

procedure TFrmAbout.UpdateFinished(Sender: TObject);
const
  ReleaseRoot = 'https://github.com/Diagoo1/VLC-Modern/releases/';
var
  Tag, Payload, Edition, Name, AssetName, Url, Digest, Arguments: string;
  Data, Item: TJSONValue;
  Assets: TJSONArray;
  Published, Running: UInt64;
  Percent: Integer;
begin
  if FUpdate = nil then Exit;
  if FUpdate.Status <> TTaskStatus.Completed then
  begin
    if Length(FUpdateProgress) > 0 then
    begin
      Percent := TInterlocked.CompareExchange(FUpdateProgress[0], 0, 0);
      if (Percent = FUpdateBar.Percent) then Exit;
      FUpdateBar.Percent := Percent;
      if FUpdateProgressFrame = nil then FUpdateStatus.Caption := Format(Translate('Downloading update %s' + #$2026 + ' %d%%'), [FUpdateTag, Percent]);
    end;
    Exit;
  end;

  FUpdateTimer.Enabled := False;
  Payload := FUpdate.Value;
  FUpdate := nil;
  FUpdateButton.Enabled := True;
  if FUpdateFile <> '' then
  begin
    FUpdateFile := '';
    FUpdateProgress := nil;
    FUpdateBar.Visible := False;
    if Assigned(FUpdateProgressFrame) then FUpdateProgressFrame.Visible := False
    else FUpdateStatus.BoundsRect := FStatusRest;
    if Payload = '' then
    begin
      FPortableUpdate := False;
      FUpdateStatus.Caption := Translate('Update download failed. Try again.');
      Exit;
    end;
    if FPortableUpdate then
    begin
      // Files are already in place (old ones kept until the next start).
      FPortableUpdate := False;
      if not RelaunchUpdatedPlayer then
      begin
        FUpdateStatus.Caption := Translate('The update was installed. Restart VLC Modern to use it.');
        Exit;
      end;
      if Assigned(FUpdateHost) then FUpdateHost.ModalResult := mrCancel
      else ModalResult := mrOk;
      Application.Terminate;
      Exit;
    end;
    // /RELAUNCH=1: Setup starts the updated player again as the signed-in user.
    Arguments := '/SILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1 /DIR="' + ExtractFileDir(Application.ExeName) + '"';
    {$IFDEF QA_HOOK}
    // The verified installer is kept for the test instead of being started.
    if GetEnvironmentVariable('VLCQA_EDITION') <> '' then
    begin
      TFile.Copy(Payload, GetEnvironmentVariable('VLCQA_UPDATE_FILE'), True);
      System.SysUtils.DeleteFile(Payload);
      FUpdateStatus.Caption := Arguments;
      Exit;
    end;
    {$ENDIF}
    if ShellExecute(Handle, 'runas', PChar(Payload), PChar(Arguments), nil, SW_SHOWNORMAL) <= 32 then
    begin
      System.SysUtils.DeleteFile(Payload);
      FUpdateStatus.Caption := Translate('The update installer could not start.');
      Exit;
    end;
    if Assigned(FUpdateHost) then FUpdateHost.ModalResult := mrCancel
    else ModalResult := mrOk;
    Application.Terminate;
    Exit;
  end;

  FUpdateStatus.Caption := Translate('Could not check for updates. Try again later.');
  Data := TJSONObject.ParseJSONValue(Payload);
  try
    if not (Data is TJSONObject) or not Data.TryGetValue<string>('tag_name', Tag) or
      not ReleaseVersion(Tag, Published) or not ReleaseVersion(RunningVersionTag, Running) then Exit;
    var Seen := TAppSettings.Create(ExtractFilePath(Application.ExeName) + 'VLCModern.ini');
    try Seen.WriteDateTime('Updates', 'LastCheck', Now); finally Seen.Free; end;
    if Published <= Running then
    begin
      FUpdateStatus.Caption := Format(Translate('You have the latest published release (%s).'), [Tag]);
      Exit;
    end;
    Edition := InstalledEdition;
    if (Edition <> '') and Data.TryGetValue<TJSONArray>('assets', Assets) then
    begin
      AssetName := 'VLC-Modern-' + Tag + '-Setup-' + Edition + '-Windows.exe';
      for Item in Assets do
        if Item.TryGetValue<string>('name', Name) and (Name = AssetName) and
          Item.TryGetValue<string>('browser_download_url', Url) and
          (Url = ReleaseRoot + 'download/' + Tag + '/' + AssetName) and
          Item.TryGetValue<string>('digest', Digest) and Digest.StartsWith('sha256:') and
          (Length(Digest) = 71) and Item.TryGetValue<Int64>('size', FUpdateBytes) and
          (FUpdateBytes > 0) then
        begin
          FUpdateTag := Tag;
          FUpdateButton.Enabled := False;
          StartUpdateDownload(Url, Digest);
          Exit;
        end;
    end;
    if (Edition = '') and PortableCanSelfUpdate(ExtractFileDir(Application.ExeName)) and
      Data.TryGetValue<TJSONArray>('assets', Assets) then
    begin
      AssetName := 'VLC-Modern-' + Tag + '-Portable-' +
        PortableEdition(ExtractFileDir(Application.ExeName)) + '-Windows.zip';
      for Item in Assets do
        if Item.TryGetValue<string>('name', Name) and (Name = AssetName) and
          Item.TryGetValue<string>('browser_download_url', Url) and
          (Url = ReleaseRoot + 'download/' + Tag + '/' + AssetName) and
          Item.TryGetValue<Int64>('size', FUpdateBytes) and (FUpdateBytes > 0) then
        begin
          FUpdateTag := Tag;
          FUpdateButton.Enabled := False;
          StartPortableUpdate(Url, FUpdateBytes);
          Exit;
        end;
    end;
    FUpdateStatus.Caption := Format(Translate('GitHub release %s is listed under Releases.'), [Tag]);
    ShellExecute(Handle, 'open', PChar(ReleaseRoot + 'tag/' + Tag), nil, nil, SW_SHOWNORMAL);
  finally
    Data.Free;
  end;
end;

procedure TFrmAbout.OpenLink(Sender: TObject);
begin
  if ShellExecute(Handle, 'open', PChar(Links[TPlayerTextButton(Sender).Tag]), nil, nil,
    SW_SHOWNORMAL) <= 32 then
    PlayerMessage('Windows could not open this link.');
end;

procedure TFrmAbout.OpenShortcuts(Sender: TObject);
begin
  if Assigned(FrmMain) then FrmMain.ShowHotkeysReference;
end;

procedure TFrmAbout.DragSurface(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  var Position := TControl(Sender).ClientToScreen(Point(X, Y));
  ReleaseCapture;
  SendMessage(Handle, WM_NCLBUTTONDOWN, HTCAPTION, MakeLParam(Position.X, Position.Y));
end;

procedure TFrmAbout.CloseOnEscape(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key <> VK_ESCAPE then Exit;
  Key := 0;
  Close;
end;

procedure TFrmAbout.FormCreate(Sender: TObject);
var
  Sheet: TAboutSheet;

  function Tile(const Caption: string; Glyph: TUiGlyph; X, Y, W, H: Single; Link: Integer; OnCard: Boolean = False): TGlyphTile;
  begin
    Result := TGlyphTile.Create(Self);
    Result.Parent := Sheet;
    Result.Caption := Caption;
    Result.Glyph := Glyph;
    Result.Beside := OnCard;
    if OnCard then PutOnCard(Result);
    Result.BoundsRect := Sheet.Place(X, Y, W, H);
    Result.Tag := Link;
    if Link >= 0 then Result.OnClick := OpenLink else Result.OnClick := OpenShortcuts;
  end;

begin
  Sheet := TAboutSheet.Create(Self);
  Sheet.Parent := Self;
  Sheet.OnMouseDown := DragSurface;
  Sheet.SetBounds(0, 0, Round(Sheet.S(SheetWidth)), Round(Sheet.S(SheetHeight)));
  ClientWidth := Sheet.Width;
  ClientHeight := Sheet.Height + Round(Sheet.S(8));
  Sheet.Version := RunningVersionTag;
  if Sheet.Version = '' then Sheet.Version := Translate('Unknown version');
  if Assigned(libvlc_get_version) then
    Sheet.Engine := 'LibVLC ' + string(AnsiString(libvlc_get_version())).Split([' '])[0];

  Tile('Developer profile', ugPerson, 424, DeveloperTop + 22, 152, 36, 1, True);
  Tile('Email', ugMail, 424, DeveloperTop + 67, 152, 36, 3, True);
  var Wide: Single := (SheetWidth - 2 * Edge - 3 * 10) / 4;
  Tile('Project on GitHub', ugCode, Edge, TilesTop, Wide, TilesHeight, 0);
  Tile('Support', ugHeart, Edge + (Wide + 10), TilesTop, Wide, TilesHeight, 2);
  Tile('Report a bug', ugBug, Edge + 2 * (Wide + 10), TilesTop, Wide, TilesHeight, 4);
  Tile('Keyboard shortcuts', ugKeyboard, Edge + 3 * (Wide + 10), TilesTop, Wide, TilesHeight, -1);

  FUpdateButton := TPlayerTextButton.Create(Self);
  FUpdateButton.Parent := Sheet;
  FUpdateButton.Caption := 'Check for updates';
  FUpdateButton.IsAccent := True;
  FUpdateButton.HelpKeyword := 'oncard';
  FUpdateButton.BoundsRect := Sheet.Place(SheetWidth - Edge - 12 - 164, UpdateTop + 12, 164, 32);
  FUpdateButton.OnClick := CheckUpdate;
  FUpdateButton.TabOrder := 0;
  OnCloseQuery := CanCloseDuringUpdate;
  FUpdateTimer := TTimer.Create(Self);
  FUpdateTimer.Enabled := False;
  FUpdateTimer.Interval := 100;
  FUpdateTimer.OnTimer := UpdateFinished;
  FUpdateStatus := TLabel.Create(Self);
  FUpdateStatus.Parent := Sheet;
  FUpdateStatus.AutoSize := False;
  FUpdateStatus.Transparent := True;
  FUpdateStatus.Layout := tlCenter;
  FUpdateStatus.WordWrap := True;
  FUpdateStatus.EllipsisPosition := epEndEllipsis;
  FUpdateStatus.ShowAccelChar := False;
  FUpdateStatus.Caption := Translate('Check GitHub for a newer VLC Modern release');
  if PlayerIsArabic then
  begin
    FUpdateStatus.Alignment := taRightJustify;
    FUpdateStatus.BiDiMode := bdRightToLeftReadingOnly;
  end;
  FUpdateStatus.BoundsRect := Sheet.Place(Edge + 50, UpdateTop + 8, 336, 40);
  FUpdateBar := TUpdateBar.Create(Self);
  FUpdateBar.Parent := Sheet;
  FUpdateBar.BoundsRect := Sheet.Place(Edge + 50, UpdateTop + 34, 336, 10);
  FUpdateBar.Visible := False;
  KeyPreview := True;
  OnKeyDown := CloseOnEscape;

  Sheet.Prepare;
  ApplyPlayerAppearance(Self);
  FUpdateStatus.Font.Size := 10;
  FUpdateStatus.Font.Color := DP_COLOR_MUTED;
end;

end.
