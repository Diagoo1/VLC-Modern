unit ComponentsWindow;

// The optional parts of the player: what is here, what is missing, and a
// download that can be watched and stopped. A download belongs to the program,
// not to the window: closing the window leaves it running.

interface

uses Vcl.Forms, System.SysUtils;

type
  TComponentPart = (cpTools, cpYouTube, cpPlayback);
  TComponentAction = (caFolder, caVersions, caRollBack, caDefault);
  TComponentOrder = reference to procedure(Part: TComponentPart; Action: TComponentAction);

  TComponentFacts = record
    Known, Installed, Restart, Offered: Boolean;
    Version: string;
  end;
  TAllComponentFacts = array[TComponentPart] of TComponentFacts;

// What is here now; read beside the window, told in it.
procedure LookAtComponents(const Tell: TProc<TAllComponentFacts>);
procedure ShowComponentsWindow(Owner: TForm; const Order: TComponentOrder);
// A line for the open window; False when it is closed.
function TellComponentsWindow(const Text: string): Boolean;
// Tell is called when a download ends with the window closed.
procedure SetComponentsNotice(const Tell: TProc<string>);
procedure StopComponentDownloads;

implementation

uses Winapi.Windows, Winapi.Messages, Winapi.GDIPAPI, Winapi.GDIPOBJ, System.Classes, System.Types,
  System.Math, System.StrUtils, System.SyncObjs, Vcl.Controls, Vcl.Graphics, Vcl.ExtCtrls, Vcl.Menus,
  PlayerChrome, CurvedControls, PremiumParts, IconSets, PlayerDialogs, PlayerMenu, PlayerLanguage, LibVLC,
  RuntimeComponents, MediaToolRuntime, PlatformMediaRuntime;

type
  TWorkState = (wsIdle, wsRunning, wsDone, wsFailed);

  TWork = record
    State: TWorkState;
    Phase, Error: string;
    Done, Total: Int64;
    Speed: Double;       // bytes in a second
    SpeedAt: UInt64;
    SpeedFrom: Int64;
    Stop: Boolean;
    Thread: TThread;
  end;

  TComponentsSheet = class(TCustomControl)
  private
    FFacts: TAllComponentFacts;
    FMain, FMore: array[TComponentPart] of TPlayerTextButton;
    FShown: array[TComponentPart] of Double;
    FSeen: array[TComponentPart] of TWorkState;
    FClock: TTimer;
    FTick: UInt64;
    FNote: string;
    FNoteUntil: UInt64;
    FMenu: TPopupMenu;
    FPicked: TComponentPart;
    FOrder: TComponentOrder;
    function S(Value: Single): Integer;
    function Place(X, Y, W, H: Single): TRect;
    function CardOf(Part: TComponentPart): TRect;
    procedure Beat(Sender: TObject);
    procedure Press(Sender: TObject);
    procedure OpenMenu(Sender: TObject);
    procedure Chosen(Sender: TObject);
    procedure Buttons;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Look; // what is installed; read beside the window
    procedure Tell(const Text: string);
  end;

  TComponentsWindow = class(TPlayerWindow)
  private
    FSheet: TComponentsSheet;
    procedure CloseOnEscape(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Fit;
  protected
    procedure DoShow; override;
  public
    constructor Create(AOwner: TComponent); override;
  end;

const
  SheetWidth = 660; Edge = 14;
  HeadHeight = 42; CardHeight = 106; CardGap = 10; FootHeight = 40;
  SheetHeight = HeadHeight + 3 * CardHeight + 2 * CardGap + FootHeight;
  Glyphs: array[TComponentPart] of TUiGlyph = (ugWand, ugPlay, ugPuzzle);
  Titles: array[TComponentPart] of string = ('Video tools (FFmpeg)', 'YouTube playback', 'Full playback plugins');
  Notes: array[TComponentPart] of string = (
    'Cut, convert and export videos.',
    'Opens YouTube and similar links inside the player.',
    'More formats, streaming protocols and devices.');

var
  Works: array[TComponentPart] of TWork;
  Guard: TCriticalSection;
  Window: TComponentsWindow;
  Notice: TProc<string>;

function SizeWords(Bytes: Double): string;
begin
  if Bytes >= 1024 * 1024 then Result := FormatFloat('0.0', Bytes / (1024 * 1024), TFormatSettings.Invariant) + ' MB'
  else Result := IntToStr(Round(Bytes / 1024)) + ' KB';
end;

// Numbers with their units keep their order inside an Arabic line.
function Numbers(const Text: string): string;
begin
  Result := Text;
  if PlayerIsArabic then Result := #$202A + Text + #$202C;
end;

function WorkOf(Part: TComponentPart): TWork;
begin
  Guard.Enter;
  try Result := Works[Part]; finally Guard.Leave; end;
end;

procedure RunWork(Part: TComponentPart);
var Failure, Resolver, Script: string;
begin
  var Halt: TFunc<Boolean> := function: Boolean begin Result := WorkOf(Part).Stop; end;
  var Step: TComponentStep := procedure(const Phase: string; Done, Total: Int64)
    begin
      Guard.Enter;
      try
        var Now := GetTickCount64;
        if Works[Part].Phase <> Phase then
        begin
          Works[Part].Phase := Phase;
          Works[Part].Speed := 0;
          Works[Part].SpeedAt := Now;
          Works[Part].SpeedFrom := Done;
        end
        else if Now - Works[Part].SpeedAt >= 400 then
        begin
          var Rate := Max(0, Done - Works[Part].SpeedFrom) * 1000 / (Now - Works[Part].SpeedAt);
          if Works[Part].Speed = 0 then Works[Part].Speed := Rate
          else Works[Part].Speed := Works[Part].Speed * 0.7 + Rate * 0.3;
          Works[Part].SpeedAt := Now;
          Works[Part].SpeedFrom := Done;
        end;
        Works[Part].Done := Done;
        Works[Part].Total := Total;
      finally Guard.Leave; end;
    end;
  Failure := '';
  try
    case Part of
      cpTools: DownloadMediaTools(Step, Halt);
      cpPlayback: DownloadFullPlaybackPlugins(Step, Halt);
    else
      // Two files, told as one: a percentage that starts again is the second.
      var First, Second: TPlatformRuntimeAsset;
      if not SelectedPlatformAssets(First, Second, Failure) then raise Exception.Create(Failure);
      Step('Connecting', 0, 0);
      var Before: Int64 := 0;
      var Now := First.Size;
      if ValidatePlatformAsset(PlatformAssetPath(First), First) then Now := Second.Size;
      var Whole := Now;
      if Now = First.Size then Inc(Whole, Second.Size);
      var Last := 0;
      if not EnsurePlatformRuntime(Halt,
        procedure(const MessageText: string; Percent: Integer)
        begin
          if (Percent < Last) and (Now <> Second.Size) then begin Before := Now; Now := Second.Size; end;
          Last := Percent;
          if StartsText('Verifying', MessageText) then Step('Checking the files', 0, 0)
          else Step('Downloading', Before + Now * Percent div 100, Whole);
        end, Resolver, Script, Failure) then
      begin
        if Halt() then raise EAbort.Create('');
        raise Exception.Create(Failure);
      end;
    end;
  except
    on E: EAbort do Failure := 'stop';
    on E: Exception do Failure := LocalizeExceptionText(E);
  end;
  if Halt() and (Failure <> '') then Failure := 'stop';
  Guard.Enter;
  try
    Works[Part].Error := '';
    if Failure = '' then Works[Part].State := wsDone
    else if Failure = 'stop' then Works[Part].State := wsIdle
    else begin Works[Part].State := wsFailed; Works[Part].Error := Failure; end;
  finally Guard.Leave; end;
  if Failure = 'stop' then Exit;
  TThread.Queue(nil, TThreadProcedure(procedure
    begin
      if (Window <> nil) or not Assigned(Notice) then Exit;
      if Failure <> '' then Notice(Failure)
      else if Part = cpPlayback then Notice('The full plugin pack is ready. Restart VLC Modern to use it.')
      else Notice(Translate(Titles[Part]) + '  ·  ' + Translate('Installed'));
    end));
end;

procedure StartWork(Part: TComponentPart);
begin
  Guard.Enter;
  try
    if Works[Part].State = wsRunning then Exit;
    if Works[Part].Thread <> nil then begin Works[Part].Thread.WaitFor; FreeAndNil(Works[Part].Thread); end;
    Works[Part] := Default(TWork);
    Works[Part].State := wsRunning;
    Works[Part].Phase := 'Connecting';
    var Worker := TThread.CreateAnonymousThread(procedure begin RunWork(Part); end);
    Worker.FreeOnTerminate := False;
    Works[Part].Thread := Worker;
    Worker.Start;
  finally Guard.Leave; end;
end;

procedure StopWork(Part: TComponentPart);
begin
  Guard.Enter;
  try Works[Part].Stop := True; finally Guard.Leave; end;
end;

procedure StopComponentDownloads;
begin
  for var Part := Low(TComponentPart) to High(TComponentPart) do StopWork(Part);
  for var Part := Low(TComponentPart) to High(TComponentPart) do
    if (Works[Part].Thread <> nil) and (WaitForSingleObject(Works[Part].Thread.Handle, 4000) = WAIT_OBJECT_0) then
      FreeAndNil(Works[Part].Thread);
end;

procedure SetComponentsNotice(const Tell: TProc<string>);
begin
  Notice := Tell;
end;

{ TComponentsSheet }

constructor TComponentsSheet.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  FMenu := TPopupMenu.Create(Self);
  FClock := TTimer.Create(Self);
  FClock.Interval := 15;
  FClock.OnTimer := Beat;
  FClock.Enabled := False;
end;

function TComponentsSheet.S(Value: Single): Integer;
begin Result := Round(Value * CurrentPPI / 96); end;

function TComponentsSheet.Place(X, Y, W, H: Single): TRect;
begin
  if PlayerIsArabic then X := SheetWidth - X - W;
  Result := Rect(S(X), S(Y), S(X + W), S(Y + H));
end;

function TComponentsSheet.CardOf(Part: TComponentPart): TRect;
begin
  Result := Place(Edge, HeadHeight + Ord(Part) * (CardHeight + CardGap), SheetWidth - 2 * Edge, CardHeight);
end;

procedure TComponentsSheet.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure LookAtComponents(const Tell: TProc<TAllComponentFacts>);
begin
  TThread.CreateAnonymousThread(procedure
    var Facts: TAllComponentFacts; Tools: TMediaToolRuntime; Problem: string;
      First, Second: TPlatformRuntimeAsset;
    begin
      for var Part := Low(TComponentPart) to High(TComponentPart) do
      begin
        Facts[Part] := Default(TComponentFacts);
        Facts[Part].Known := True;
        Facts[Part].Offered := True;
      end;
      try
        Facts[cpTools].Installed := ResolveMediaToolRuntime(Tools, Problem);
        Facts[cpTools].Version := 'FFmpeg';
        if Facts[cpTools].Installed then Facts[cpTools].Version := 'FFmpeg ' + Copy(Tools.Version, 1, 24);
      except end;
      try
        Facts[cpYouTube].Installed := PlatformRuntimeInstalled;
        Facts[cpYouTube].Offered := SelectedPlatformAssets(First, Second, Problem);
        if Facts[cpYouTube].Offered then Facts[cpYouTube].Version := 'yt-dlp ' + First.Version
        else Facts[cpYouTube].Version := Translate(Problem);
        if Facts[cpYouTube].Offered and not Facts[cpYouTube].Installed then
          Facts[cpYouTube].Version := Facts[cpYouTube].Version + '  ·  ' + SizeWords(First.Size + Second.Size);
      except end;
      try
        Facts[cpPlayback].Installed := FullPlaybackPluginsInstalled;
        Facts[cpPlayback].Restart := PlaybackPluginsPending;
        Facts[cpPlayback].Version := 'LibVLC';
        if Assigned(libvlc_get_version) then
          Facts[cpPlayback].Version := 'LibVLC ' + string(AnsiString(libvlc_get_version())).Split([' '])[0];
      except end;
      if not Facts[cpTools].Installed then Facts[cpTools].Version := Facts[cpTools].Version + '  ·  ' + SizeWords(ToolsPackageBytes);
      if not Facts[cpPlayback].Installed then Facts[cpPlayback].Version := Facts[cpPlayback].Version + '  ·  ' + SizeWords(PluginsPackageBytes);
      TThread.Queue(nil, TThreadProcedure(procedure
        begin
          Tell(Facts);
        end));
    end).Start;
end;

procedure TComponentsSheet.Look;
begin
  var Sheet := Self;
  LookAtComponents(procedure(Facts: TAllComponentFacts)
    begin
      if (Window = nil) or (Window.FSheet <> Sheet) then Exit;
      Sheet.FFacts := Facts;
      Sheet.Buttons;
      Sheet.Invalidate;
    end);
end;

procedure TComponentsSheet.Tell(const Text: string);
begin
  FNote := Text;
  FNoteUntil := GetTickCount64 + 9000;
  FClock.Enabled := True;
  Invalidate;
  Look;
end;

// What each row can do now.
procedure TComponentsSheet.Buttons;
begin
  for var Part := Low(TComponentPart) to High(TComponentPart) do
  begin
    var Work := WorkOf(Part);
    var Words := '';
    if Work.State = wsRunning then Words := 'Cancel'
    else if not FFacts[Part].Known or not FFacts[Part].Offered or FFacts[Part].Restart then
    else if Work.State = wsFailed then Words := 'Try again'
    else if not FFacts[Part].Installed then Words := 'Install';
    if Words <> '' then
    begin
      FMain[Part].Caption := Translate(Words);
      FMain[Part].IsAccent := Work.State <> wsRunning;
      FMain[Part].Enabled := (Work.State <> wsRunning) or not Work.Stop;
      // Alone in its row, it stands at the edge.
      var X: Single := SheetWidth - Edge - 16 - 112;
      if Work.State <> wsRunning then X := X - 42;
      FMain[Part].BoundsRect := Place(X, HeadHeight + Ord(Part) * (CardHeight + CardGap) + 17, 112, 34);
    end;
    FMain[Part].Visible := Words <> '';
    FMore[Part].Visible := Work.State <> wsRunning;
  end;
end;

procedure TComponentsSheet.Beat(Sender: TObject);
begin
  var Now := GetTickCount64;
  var Passed := EnsureRange(Int64(Now - FTick), 1, 100);
  FTick := Now;
  var Busy := False;
  for var Part := Low(TComponentPart) to High(TComponentPart) do
  begin
    var Work := WorkOf(Part);
    if Work.State <> FSeen[Part] then
    begin
      if FSeen[Part] = wsRunning then Look;
      if Work.State = wsRunning then FShown[Part] := 0;
      FSeen[Part] := Work.State;
      Buttons;
      Invalidate;
    end;
    if Work.State <> wsRunning then Continue;
    Busy := True;
    // The bar follows the numbers without a jerk.
    if Work.Total > 0 then
      FShown[Part] := FShown[Part] + (Work.Done / Work.Total - FShown[Part]) * (1 - Exp(-Passed / 160));
    var Card := CardOf(Part);
    InvalidateRect(Handle, @Card, False);
  end;
  if (FNote <> '') and (Now > FNoteUntil) then begin FNote := ''; Invalidate; end;
  FClock.Enabled := Busy or (FNote <> '');
end;

procedure TComponentsSheet.Press(Sender: TObject);
begin
  var Part := TComponentPart(TControl(Sender).Tag);
  if WorkOf(Part).State = wsRunning then StopWork(Part) else StartWork(Part);
  FTick := GetTickCount64;
  FClock.Enabled := True;
  Beat(nil);
  Buttons;
end;

procedure TComponentsSheet.OpenMenu(Sender: TObject);

  procedure Add(const Words: string; Action: TComponentAction);
  begin
    var Line := TMenuItem.Create(FMenu);
    Line.Caption := Translate(Words);
    Line.Tag := Ord(Action);
    Line.OnClick := Chosen;
    FMenu.Items.Add(Line);
  end;

begin
  if PlayerMenuJustClosed(FMenu.Items) then Exit;
  FPicked := TComponentPart(TControl(Sender).Tag);
  FMenu.Items.Clear;
  Add('Install from a folder...', caFolder);
  Add('Choose an installed version...', caVersions);
  Add('Go back to the previous version', caRollBack);
  if FPicked <> cpTools then Add('Use the default version', caDefault);
  var Button := TPlayerTextButton(Sender);
  ShowPlayerMenu(GetParentForm(Self) as TForm, FMenu.Items,
    Button.ClientToScreen(Point(IfThen(PlayerIsArabic, 0, Button.Width), Button.Height + S(4))), 0, nil, not PlayerIsArabic);
end;

procedure TComponentsSheet.Chosen(Sender: TObject);
begin
  if Assigned(FOrder) then FOrder(FPicked, TComponentAction(TMenuItem(Sender).Tag));
end;

procedure TComponentsSheet.Paint;
var U: Single; Near, Far: Cardinal;

  function Wide(const Text: string; Points: Integer; Bold: Boolean): Integer;
  begin
    Canvas.Font.Name := PlayerUIFont;
    Canvas.Font.Size := Points;
    if Bold then Canvas.Font.Style := [fsBold] else Canvas.Font.Style := [];
    Result := Round(Canvas.TextWidth(Text) / U);
  end;

  // A small word on a soft tint; the tint says how things stand.
  procedure Pill(X, Y: Single; const Text: string; Tint: TColor; Glyph: TUiGlyph);
  begin
    var W := Wide(Text, 8, False) + 32;
    var R := Place(X, Y, W, 20);
    var Ink := MixColor(Tint, DP_COLOR_TEXT, 0.25);
    var G := SmoothGraphics(Canvas.Handle);
    try
      FillRound(G, R, 10 * U, MakeGDIColor(Tint, 34), 0);
      var Spot := Place(X + 7, Y + 3, 14, 14);
      DrawUiGlyph(G, Glyph, Spot.CenterPoint.X, Spot.CenterPoint.Y, 13 * U, MakeGDIColor(Ink));
    finally G.Free; end;
    DrawWords(Canvas, Text, Place(X + 24, Y, W - 28, 20), 8, Ink, Near);
  end;

  procedure Bar(Part: TComponentPart; const Work: TWork; X, Y, W: Single);
  const High = 6;
  begin
    var Track := Place(X, Y, W, High);
    var G := SmoothGraphics(Canvas.Handle);
    try
      FillRound(G, Track, High * U / 2, MakeGDIColor(DP_COLOR_TEXT, 26), 0);
      var From := 0.0; var Till := FShown[Part];
      if Work.Total <= 0 then
      begin
        // No numbers in this phase: a part of the bar travels.
        var P := Frac(GetTickCount64 mod 1500 / 1500);
        From := Max(0, P * 1.35 - 0.35);
        Till := Min(1, P * 1.35);
      end;
      if (Till - From) * W < High then Exit;
      var Fill := Place(X + From * W, Y, (Till - From) * W, High);
      var Path := TGPGraphicsPath.Create;
      var Ends := MakeRect(Fill.Left - 1.0, Fill.Top, Fill.Width + 2, Fill.Height);
      var Dark := MixColor(DP_COLOR_ACCENT, DP_COLOR_ELEVATED, 0.35);
      var Brush: TGPLinearGradientBrush;
      if PlayerIsArabic then Brush := TGPLinearGradientBrush.Create(Ends, MakeGDIColor(DP_COLOR_ACCENT), MakeGDIColor(Dark), LinearGradientModeHorizontal)
      else Brush := TGPLinearGradientBrush.Create(Ends, MakeGDIColor(Dark), MakeGDIColor(DP_COLOR_ACCENT), LinearGradientModeHorizontal);
      try
        RoundShape(Path, Fill, High * U / 2, False);
        G.FillPath(Brush, Path);
      finally Brush.Free; Path.Free; end;
    finally G.Free; end;
  end;

  procedure Card(Part: TComponentPart);
  const Green = TColor($0078B45A); Amber = TColor($0040A0E0); Red = TColor($005C5CE0);
  begin
    var Work := WorkOf(Part);
    var Facts := FFacts[Part];
    var Top: Single := HeadHeight + Ord(Part) * (CardHeight + CardGap);
    var G := SmoothGraphics(Canvas.Handle);
    try
      FillRound(G, CardOf(Part), 14 * U, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
      var Badge := Place(Edge + 16, Top + 18, 48, 48);
      FillRound(G, Badge, 13 * U, MakeGDIColor(DP_COLOR_ACCENT, 28), 0);
      DrawUiGlyph(G, Glyphs[Part], Badge.CenterPoint.X, Badge.CenterPoint.Y, 25 * U, MakeGDIColor(DP_COLOR_ACCENT));
    finally G.Free; end;
    const Left = Edge + 80;
    const Right = SheetWidth - Edge - 16;
    var Title := Translate(Titles[Part]);
    DrawWords(Canvas, Title, Place(Left, Top + 15, 260, 24), 11, DP_COLOR_TEXT, Near, True);
    var After: Single := Left + Min(260, Wide(Title, 11, True)) + 12;
    if Work.State = wsRunning then
    else if Facts.Restart then Pill(After, Top + 17, Translate('Restart required'), Amber, ugUpdate)
    else if Facts.Installed then Pill(After, Top + 17, Translate('Installed'), Green, ugDone)
    else if Facts.Known then Pill(After, Top + 17, Translate('Not installed'), DP_COLOR_MUTED, ugDownload);
    DrawWords(Canvas, Translate(Notes[Part]), Place(Left, Top + 40, Right - Left - 170, 20), 9, DP_COLOR_MUTED, Near);
    if Work.State <> wsRunning then
    begin
      var Text := Facts.Version;
      var Colour: TColor := MixColor(DP_COLOR_MUTED, DP_COLOR_ELEVATED, 0.15);
      if Work.State = wsFailed then begin Text := Work.Error; Colour := MixColor(Red, DP_COLOR_TEXT, 0.35); end;
      DrawWords(Canvas, Text, Place(Left, Top + 68, Right - Left, 20), 8, Colour, Near, False, Work.State <> wsFailed);
      Exit;
    end;
    var Words := Translate(Work.Phase);
    if Work.Stop then Words := Translate('Cancelling...');
    if Work.Total > 0 then
    begin
      Words := Words + '  ·  ' + Numbers(SizeWords(Work.Done) + ' / ' + SizeWords(Work.Total));
      if Work.Speed > 1024 then
      begin
        Words := Words + '  ·  ' + Numbers(SizeWords(Work.Speed) + '/s');
        var Rest := Round((Work.Total - Work.Done) / Work.Speed);
        if Rest > 0 then Words := Words + '  ·  ' + Format(Translate('~%d:%.2d remaining'), [Rest div 60, Rest mod 60]);
      end;
      DrawWords(Canvas, IntToStr(Floor(FShown[Part] * 100 + 0.5)) + '%', Place(Right - 60, Top + 66, 60, 20), 9, DP_COLOR_TEXT, Far, True, True);
    end;
    DrawWords(Canvas, Words, Place(Left, Top + 66, Right - Left - 64, 20), 8, DP_COLOR_MUTED, Near);
    Bar(Part, Work, Left, Top + 89, Right - Left);
  end;

begin
  U := CurrentPPI / 96;
  Near := DT_LEFT; Far := DT_RIGHT;
  if PlayerIsArabic then begin Near := DT_RIGHT; Far := DT_LEFT; end;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  DrawWords(Canvas, Translate('Optional parts. The player works without them.'), Place(Edge + 2, 6, 480, 28), 9, DP_COLOR_MUTED, Near);
  var Here := 0; var Known := True;
  for var Part := Low(TComponentPart) to High(TComponentPart) do
  begin
    Inc(Here, Ord(FFacts[Part].Installed));
    Known := Known and FFacts[Part].Known;
  end;
  if Known then DrawWords(Canvas, Format(Translate('%d of %d installed'), [Here, Length(FFacts)]),
    Place(SheetWidth - Edge - 182, 6, 180, 28), 9, DP_COLOR_TEXT, Far, True);
  for var Part := Low(TComponentPart) to High(TComponentPart) do Card(Part);
  var Y := SheetHeight - FootHeight + 6;
  var G := SmoothGraphics(Canvas.Handle);
  var Glyph := ugShield;
  if FNote <> '' then Glyph := ugInfo;
  try
    var Spot := Place(Edge + 4, Y, 18, 28);
    DrawUiGlyph(G, Glyph, Spot.CenterPoint.X, Spot.CenterPoint.Y, 17 * U, MakeGDIColor(IfThen(FNote <> '', DP_COLOR_ACCENT, DP_COLOR_MUTED)));
  finally G.Free; end;
  var Foot := FNote;
  if Foot = '' then Foot := Translate('Every file is checked before it is used.');
  DrawWords(Canvas, Foot, Place(Edge + 30, Y, SheetWidth - 2 * Edge - 34, 28), 9, IfThen(FNote <> '', DP_COLOR_TEXT, DP_COLOR_MUTED), Near);
end;

{ TComponentsWindow }

constructor TComponentsWindow.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner);
  Caption := 'Components';
  Position := poDesigned;
  BorderStyle := bsDialog;
  FSheet := TComponentsSheet.Create(Self);
  FSheet.Parent := Self;
  for var Part := Low(TComponentPart) to High(TComponentPart) do
  begin
    var Main := TPlayerTextButton.Create(Self);
    Main.Parent := FSheet;
    Main.HelpKeyword := 'oncard';
    Main.Tag := Ord(Part);
    Main.OnClick := FSheet.Press;
    Main.Visible := False;
    FSheet.FMain[Part] := Main;
    var More := TPlayerTextButton.Create(Self);
    More.Parent := FSheet;
    More.HelpKeyword := 'oncard';
    More.Tag := Ord(Part);
    More.EllipsisIcon := True;
    More.Hint := 'More';
    More.ShowHint := True;
    More.OnClick := FSheet.OpenMenu;
    FSheet.FMore[Part] := More;
    FSheet.FSeen[Part] := WorkOf(Part).State;
  end;
  KeyPreview := True;
  OnKeyDown := CloseOnEscape;
  Fit;
  ApplyPlayerAppearance(Self);
  FSheet.Buttons;
end;

// The size for this screen, known for certain once the window is about to show.
procedure TComponentsWindow.Fit;
begin
  var Bar := 0; // the title bar is one of the controls
  for var I := 0 to ControlCount - 1 do
    if Controls[I] is TModernTitleBar then Bar := Controls[I].Height;
  ClientWidth := FSheet.S(SheetWidth);
  ClientHeight := Bar + FSheet.S(SheetHeight);
  FSheet.SetBounds(0, Bar, ClientWidth, ClientHeight - Bar);
  for var Part := Low(TComponentPart) to High(TComponentPart) do
  begin
    var Top: Single := HeadHeight + Ord(Part) * (CardHeight + CardGap) + 17;
    FSheet.FMain[Part].BoundsRect := FSheet.Place(SheetWidth - Edge - 16 - 34 - 8 - 112, Top, 112, 34);
    FSheet.FMore[Part].BoundsRect := FSheet.Place(SheetWidth - Edge - 16 - 34, Top, 34, 34);
  end;
end;

procedure TComponentsWindow.DoShow;
begin
  Fit;
  var Host := Owner as TForm;
  var Area := Host.Monitor.WorkareaRect;
  Left := EnsureRange(Host.Left + (Host.Width - Width) div 2, Area.Left, Max(Area.Left, Area.Right - Width));
  Top := EnsureRange(Host.Top + (Host.Height - Height) div 2, Area.Top, Max(Area.Top, Area.Bottom - Height));
  inherited;
end;

procedure TComponentsWindow.CloseOnEscape(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then begin Key := 0; Close; end;
end;

procedure ShowComponentsWindow(Owner: TForm; const Order: TComponentOrder);
begin
  if Window <> nil then begin Window.BringToFront; Exit; end;
  Window := TComponentsWindow.Create(Owner);
  try
    Window.FSheet.FOrder := Order;
    Window.FSheet.FTick := GetTickCount64;
    Window.FSheet.FClock.Enabled := True;
    Window.FSheet.Look;
    Window.ShowModal;
  finally FreeAndNil(Window); end;
end;

function TellComponentsWindow(const Text: string): Boolean;
begin
  Result := Window <> nil;
  if Result then Window.FSheet.Tell(Translate(Text));
end;

initialization
  Guard := TCriticalSection.Create;
finalization
  Guard.Free;
end.
