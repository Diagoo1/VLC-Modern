unit SheetWindow;

// The base of the player's designed windows: cards on a quiet sheet, icons in
// soft tiles, the buttons at the end without a band. Measures are design units
// (96 dpi) from the leading edge, so Arabic mirrors by itself.

interface

uses Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types, Vcl.Forms, Vcl.Controls,
  Vcl.StdCtrls, Vcl.Graphics, PlayerChrome, CurvedControls, ComboMenus, PremiumParts, IconSets, PlayerListSkin;

type
  TSheetWindow = class;

  TSheet = class(TCustomControl)
  private
    FWindow: TSheetWindow;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure CMDragSpot(var Msg: TMessage); message CM_DRAGSPOT;
  protected
    procedure Paint; override;
  end;

  TSheetWindow = class(TPlayerWindow)
  private type
    TListPlan = record List: TListBox; Glyph: TRowGlyph; Note: TRowNote; Empty: string; end;
  private
    FLists: TArray<TListPlan>;
    FNative: TArray<TWinControl>; // words of the language of the window
    FLatin: TArray<TWinControl>; // addresses and paths read from the left in every language
    FReady, FBusy, FPlaced: Boolean;
    FStart: TPoint; // the first size of a window that can be resized
    procedure CMDialogKey(var Msg: TCMDialogKey); message CM_DIALOGKEY;
  protected
    FSheet: TSheet;
    FWide, FHigh: Integer; // of the sheet, in design units
    FSizable: Boolean;
    FKeepsEsc: Boolean; // a player has its own use for Esc
    FStrip: Integer; // where the buttons of the first line begin, from the leading edge
    function S(Value: Single): Integer;
    function Spot(X, Y, W, H: Single): TRect;
    procedure Place(Control: TControl; X, Y, W, H: Single);
    // Puts everything in its place and tells how high the sheet has to be.
    function Arrange: Integer; virtual; abstract;
    procedure DrawSheet(Canvas: TCanvas); virtual;
    function NewCard(Glyph: TUiGlyph; const Title, Note: string): TPageCard;
    function NewButton(const Words: string; Action: TNotifyEvent): TPlayerTextButton;
    function NewEdit(const Value: string; LeftToRight: Boolean): TEdit;
    function NewDrop(const Names: array of string): TPlayerDropList;
    function NewList(const Glyph: TRowGlyph; const Note: TRowNote = nil; const Empty: string = ''): TListBox;
    // Buttons at the end of a row, the first of them outermost; and at its start.
    procedure Foot(Y: Integer; const AtEnd, AtStart: array of TPlayerTextButton);
    // The first line under the title: what the window is for, and its tools at the end.
    procedure Strip(const Tools: array of TPlayerTextButton);
    procedure DrawStrip(Canvas: TCanvas; const Words: string);
    procedure DrawNothing(Canvas: TCanvas; const R: TRect; Glyph: TUiGlyph; const Words: string);
    function ButtonWide(Button: TPlayerTextButton; Least: Integer = 100): Integer;
    function TallOf(const Text: string; Points, Wide: Integer): Integer;
    procedure DrawPassage(Canvas: TCanvas; const Text: string; const R: TRect; Points: Integer; Colour: TColor);
    procedure DrawTile(Canvas: TCanvas; Glyph: TUiGlyph; const R: TRect);
    // At the end of a constructor: the look, then who stands on a card.
    procedure ReadsFromLeft(Control: TWinControl);
    procedure Dress(const OnCards: array of TControl);
    procedure Fit;
    procedure DoShow; override;
    procedure Resize; override;
  public
    constructor CreateSheet(AOwner: TComponent; const Title: string; Wide: Integer);
  end;

const
  SheetEdge = 14; SheetGap = 10; StripHigh = 54; // the first line with the space around it

// The icon that goes with what a line says; Fallback when nothing fits.
function GlyphFor(const Text: string; Fallback: TUiGlyph): TUiGlyph;
function GlyphOfFile(const Name: string): TUiGlyph;

implementation

uses System.Math, System.StrUtils, PlayerDialogs, PlayerLanguage;

function GlyphFor(const Text: string; Fallback: TUiGlyph): TUiGlyph;
type
  TPair = record Words: string; Glyph: TUiGlyph; end;
const
  Pairs: array[0..41] of TPair = (
    (Words: 'delete|remove|cancel future|clear |erase'; Glyph: ugDelete),
    (Words: 'replace|overwrite'; Glyph: ugWarning),
    (Words: 'power|quit|sleep|hibernate|shut down|restart|lock '; Glyph: ugClock),
    (Words: 'subtitle|caption|srt'; Glyph: ugCaptions),
    (Words: 'translate|language'; Glyph: ugLanguage),
    (Words: 'bookmark'; Glyph: ugPin),
    (Words: 'record|dvr'; Glyph: ugVideo),
    (Words: 'schedule|padding|minutes|every day|time|duration|once|weekly|catch-up'; Glyph: ugClock),
    (Words: 'epg|programme|guide|xmltv'; Glyph: ugCalendar),
    (Words: 'settings profile'; Glyph: ugOptions),
    (Words: 'viewer|profile|actor'; Glyph: ugPerson),
    (Words: 'pin|key|password|unlock|certificate|token|sign'; Glyph: ugKey),
    (Words: 'policy|parental'; Glyph: ugShield),
    (Words: 'smb|network folder|network librar|share|folder|directory'; Glyph: ugFolder),
    (Words: 'ftp|server|serial|device id|endpoint|remote|lan '; Glyph: ugServer),
    (Words: 'network|http|api|archive url|address'; Glyph: ugGlobe),
    (Words: 'channel|live'; Glyph: ugChannel),
    (Words: 'music|audio|crossfade|gapless|sound|speaker|mp3|flac'; Glyph: ugMusic),
    (Words: 'favorite|favourite'; Glyph: ugHeart),
    (Words: 'watched|continue watching|recent'; Glyph: ugHistory),
    (Words: 'play|resume|open|go to'; Glyph: ugPlay),
    (Words: 'edit|rename|correct'; Glyph: ugEdit),
    (Words: 'new |create|add |save'; Glyph: ugAdd),
    (Words: 'search|find|contains'; Glyph: ugSearch),
    (Words: 'colour|color|accent|theme'; Glyph: ugImageEdit),
    (Words: 'hdr|sdr|video|movie|film|mp4|mkv|mpeg|series|episode|season|media'; Glyph: ugFilm),
    (Words: 'download|update|refresh'; Glyph: ugDownload),
    (Words: 'library|playlist|rule'; Glyph: ugList),
    (Words: 'speed|limit'; Glyph: ugClock),
    (Words: 'tile|grid'; Glyph: ugGrid),
    (Words: 'version|runtime|component'; Glyph: ugPuzzle),
    (Words: 'title|name|label'; Glyph: ugText),
    (Words: #$062D#$0630#$0641; Glyph: ugDelete),                      // حذف
    (Words: #$062A#$0631#$062C#$0645; Glyph: ugCaptions),              // ترجم
    (Words: #$062A#$0633#$062C#$064A#$0644; Glyph: ugVideo),           // تسجيل
    (Words: #$0627#$0644#$0631#$0642#$0645+'|'#$0643#$0644#$0645#$0629; Glyph: ugKey), // الرقم، كلمة
    (Words: #$0628#$062D#$062B; Glyph: ugSearch),                      // بحث
    (Words: #$062A#$0648#$0642#$064A#$062A+'|'#$0645#$062F#$0629; Glyph: ugClock), // توقيت، مدة
    (Words: #$0645#$0634#$0627#$0647#$062F; Glyph: ugPerson),          // مشاهد
    (Words: #$0645#$062C#$0644#$062F; Glyph: ugFolder),                // مجلد
    (Words: #$062F#$0644#$064A#$0644; Glyph: ugCalendar),              // دليل
    (Words: #$0642#$0646#$0627#$0629; Glyph: ugChannel));              // قناة
begin
  var Plain := LowerCase(SourceOf(Text)) + ' ';
  for var Pair in Pairs do
    for var Word in Pair.Words.Split(['|']) do
    begin
      var At := Pos(Word, Plain);
      // From the start of a word: "pin" is not in "looping".
      if (At = 1) or ((At > 1) and not CharInSet(Plain[At - 1], ['a'..'z'])) then Exit(Pair.Glyph);
    end;
  Result := Fallback;
end;

function GlyphOfFile(const Name: string): TUiGlyph;
begin
  var Kind := LowerCase(ExtractFileExt(Name));
  if MatchStr(Kind, ['.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.ts', '.m2ts', '.mts', '.vob', '.3gp', '.mpg', '.mpeg',
    '.ogv', '.m4v', '.divx', '.rm', '.rmvb', '.asf']) then Exit(ugFilm);
  if MatchStr(Kind, ['.mp3', '.flac', '.wav', '.aac', '.m4a', '.ogg', '.wma', '.opus', '.ac3', '.dts', '.mka', '.ape']) then Exit(ugMusic);
  if MatchStr(Kind, ['.srt', '.ass', '.ssa', '.vtt', '.sub', '.idx']) then Exit(ugCaptions);
  if MatchStr(Kind, ['.m3u', '.m3u8', '.pls', '.xspf']) then Exit(ugList);
  if MatchStr(Kind, ['.png', '.jpg', '.jpeg', '.bmp', '.gif', '.webp']) then Exit(ugPicture);
  if Kind = '.iso' then Exit(ugDisc);
  Result := ugFileLink;
end;

{ TSheet }

procedure TSheet.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TSheet.CMDragSpot(var Msg: TMessage);
begin Msg.Result := 1; end;

procedure TSheet.Paint;
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  FWindow.DrawSheet(Canvas);
end;

{ TSheetWindow }

procedure TSheetWindow.CMDialogKey(var Msg: TCMDialogKey);
begin
  inherited;
  // A button that answers Esc comes first; without one it is the cross.
  if (Msg.Result = 0) and not FKeepsEsc and (Msg.CharCode = VK_ESCAPE) and (GetKeyState(VK_MENU) >= 0) then begin Msg.Result := 1; Close; end;
end;

constructor TSheetWindow.CreateSheet(AOwner: TComponent; const Title: string; Wide: Integer);
begin
  inherited CreateNew(AOwner);
  Caption := Title;
  BorderStyle := bsSingle; // a dialog style has another frame than the main window
  Position := poDesigned;
  Font.Name := PlayerUIFont;
  Font.Size := 10;
  Color := DP_COLOR_SURFACE;
  FWide := Wide;
  FSheet := TSheet.Create(Self);
  FSheet.FWindow := Self;
  // It holds controls: painting leaves them out (WS_CLIPCHILDREN) instead of going over them.
  FSheet.ControlStyle := FSheet.ControlStyle + [csOpaque, csAcceptsControls];
  FSheet.DoubleBuffered := True;
  FSheet.Parent := Self;
end;

function TSheetWindow.S(Value: Single): Integer;
begin Result := Round(Value * CurrentPPI / 96); end;

function TSheetWindow.Spot(X, Y, W, H: Single): TRect;
begin
  Result := Rect(S(X), S(Y), S(X + W), S(Y + H));
  if PlayerIsArabic then Result := Rect(FSheet.Width - Result.Right, Result.Top, FSheet.Width - Result.Left, Result.Bottom);
end;

procedure TSheetWindow.Place(Control: TControl; X, Y, W, H: Single);
begin
  var R := Spot(X, Y, W, H);
  if Control is TListBox then begin PlacePlayerList(TListBox(Control), R); Exit; end;
  if (Control is TEdit) and (Control.Parent is TModernCardPanel) then Control := Control.Parent;
  Control.BoundsRect := R;
end;

procedure TSheetWindow.DrawSheet(Canvas: TCanvas);
begin
end;

function TSheetWindow.NewCard(Glyph: TUiGlyph; const Title, Note: string): TPageCard;
begin
  Result := TPageCard.Create(Self);
  Result.Parent := FSheet;
  Result.Tell(Glyph, Title, Note);
end;

function TSheetWindow.NewButton(const Words: string; Action: TNotifyEvent): TPlayerTextButton;
begin
  Result := TPlayerTextButton.Create(Self);
  Result.Parent := FSheet;
  Result.Caption := Translate(Words);
  Result.Font.Size := 10;
  Result.OnClick := Action;
end;

function TSheetWindow.NewEdit(const Value: string; LeftToRight: Boolean): TEdit;
begin
  Result := TEdit.Create(Self);
  Result.Parent := FSheet;
  Result.AutoSize := False;
  Result.Text := Value;
  if LeftToRight then FLatin := FLatin + [Result] else FNative := FNative + [Result];
end;

function TSheetWindow.NewDrop(const Names: array of string): TPlayerDropList;
begin
  Result := TPlayerDropList.Create(Self);
  Result.Parent := FSheet;
  for var Name in Names do Result.Items.Add(Translate(Name));
end;

function TSheetWindow.NewList(const Glyph: TRowGlyph; const Note: TRowNote; const Empty: string): TListBox;
begin
  Result := TListBox.Create(Self);
  Result.Parent := FSheet;
  Result.BorderStyle := bsNone;
  var Plan: TListPlan;
  Plan.List := Result; Plan.Glyph := Glyph; Plan.Note := Note; Plan.Empty := Empty;
  FLists := FLists + [Plan];
end;

function TSheetWindow.ButtonWide(Button: TPlayerTextButton; Least: Integer): Integer;
begin
  Result := Max(Least, MulDiv(Button.NeededWidth, 96, CurrentPPI) + 12);
end;

procedure TSheetWindow.Foot(Y: Integer; const AtEnd, AtStart: array of TPlayerTextButton);
begin
  var W := AnswerWidth(AtEnd);
  var X := FWide - SheetEdge;
  for var Button in AtEnd do
    if (Button <> nil) and Button.Visible then
    begin
      Dec(X, W);
      Place(Button, X, Y, W, AnswerHeight);
      Dec(X, AnswerGap);
    end;
  W := AnswerWidth(AtStart);
  X := SheetEdge;
  for var Button in AtStart do
    if (Button <> nil) and Button.Visible then
    begin
      Place(Button, X, Y, W, AnswerHeight);
      Inc(X, W + AnswerGap);
    end;
end;

procedure TSheetWindow.Strip(const Tools: array of TPlayerTextButton);
begin
  var X := FWide - SheetEdge;
  for var Button in Tools do
    if Button.Visible then
    begin
      Button.CornerRadius := 10;
      var W := 34;
      if not Button.IconOnly then W := ButtonWide(Button, 80);
      Dec(X, W);
      Place(Button, X, 10, W, 34);
      Dec(X, 8);
    end;
  FStrip := X;
end;

procedure TSheetWindow.DrawStrip(Canvas: TCanvas; const Words: string);
begin
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  DrawWords(Canvas, Words, Spot(SheetEdge + 6, 10, FStrip - SheetEdge - 12, 34), 9, DP_COLOR_MUTED, Near);
end;

procedure TSheetWindow.DrawNothing(Canvas: TCanvas; const R: TRect; Glyph: TUiGlyph; const Words: string);
begin
  var U: Single := CurrentPPI / 96;
  var Middle := (R.Top + R.Bottom) div 2;
  var G := SmoothGraphics(Canvas.Handle);
  try
    FillRound(G, R, 12 * U, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
    DrawUiGlyph(G, Glyph, (R.Left + R.Right) / 2, Middle - 22 * U, 34 * U, MakeGDIColor(DP_COLOR_MUTED));
  finally G.Free; end;
  DrawWords(Canvas, Words, Rect(R.Left + S(20), Middle + S(6), R.Right - S(20), Middle + S(30)), 10, DP_COLOR_MUTED, DT_CENTER);
end;

procedure SetPassage(Canvas: TCanvas; Points: Integer);
begin
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Style := [];
  Canvas.Font.Size := Points;
end;

function PassageFlags: Cardinal;
begin
  Result := DT_WORDBREAK or DT_NOPREFIX or DT_EDITCONTROL;
  if PlayerIsArabic then Result := Result or DT_RIGHT or DT_RTLREADING;
end;

function TSheetWindow.TallOf(const Text: string; Points, Wide: Integer): Integer;
begin
  var R := Rect(0, 0, S(Wide), 0);
  SetPassage(Canvas, Points);
  DrawText(Canvas.Handle, PChar(Text), Length(Text), R, PassageFlags or DT_CALCRECT);
  Result := MulDiv(R.Height, 96, CurrentPPI) + 1;
end;

procedure TSheetWindow.DrawPassage(Canvas: TCanvas; const Text: string; const R: TRect; Points: Integer; Colour: TColor);
begin
  var Area := R;
  SetPassage(Canvas, Points);
  Canvas.Font.Color := Colour;
  Canvas.Brush.Style := bsClear;
  DrawText(Canvas.Handle, PChar(Text), Length(Text), Area, PassageFlags or DT_END_ELLIPSIS);
end;

procedure TSheetWindow.DrawTile(Canvas: TCanvas; Glyph: TUiGlyph; const R: TRect);
begin
  var G := SmoothGraphics(Canvas.Handle);
  try PaintBadge(G, Glyph, R, R.Width / 34); finally G.Free; end;
end;

type
  TOpenControl = class(TWinControl);

procedure TSheetWindow.ReadsFromLeft(Control: TWinControl);
begin
  FLatin := FLatin + [Control];
end;

procedure TSheetWindow.Dress(const OnCards: array of TControl);
begin
  if FSizable then begin BorderStyle := bsSizeable; FStart := Point(FWide, FHigh); end;
  ApplyPlayerAppearance(Self);
  for var Plan in FLists do
  begin
    StylePlayerList(Plan.List, Plan.Empty);
    DressPlayerList(Plan.List, Plan.Glyph, Plan.Note);
  end;
  if PlayerIsArabic then
    for var Control in FNative do TOpenControl(Control).BiDiMode := bdRightToLeft;
  for var Control in FLatin do TOpenControl(Control).BiDiMode := bdLeftToRight;
  for var Control in OnCards do PutOnCard(Control);
  FReady := True;
  Fit;
end;

procedure TSheetWindow.Fit;
begin
  if not FReady or FBusy then Exit;
  FBusy := True;
  try
    var Bar := 0;
    if not Bare then Bar := S(TitleBarHeight);
    if not Bare and (WindowState = wsMaximized) then Inc(Bar, S(8));
    if FSizable then
    begin
      var Rim := S(5); // left to the window, which is resized by it
      if WindowState = wsMaximized then Rim := 0;
      FSheet.SetBounds(Rim, Bar, Max(1, ClientWidth - 2 * Rim), Max(1, ClientHeight - Bar - Rim));
      FWide := MulDiv(FSheet.Width, 96, CurrentPPI);
      FHigh := MulDiv(FSheet.Height, 96, CurrentPPI);
      Arrange;
    end
    else
    begin
      FSheet.SetBounds(0, Bar, S(FWide), Max(1, FSheet.Height));
      FHigh := Arrange;
      Constraints.MinHeight := 0; Constraints.MinWidth := 0;
      ClientWidth := S(FWide);
      ClientHeight := Bar + S(FHigh);
      FSheet.SetBounds(0, Bar, ClientWidth, ClientHeight - Bar);
    end;
    FSheet.Invalidate;
  finally FBusy := False; end;
end;

procedure TSheetWindow.Resize;
begin
  inherited;
  if FSizable then Fit;
end;

procedure TSheetWindow.DoShow;
begin
  if FSizable and not FPlaced then
  begin
    ClientWidth := S(FStart.X);
    ClientHeight := S(FStart.Y);
  end;
  Fit;
  if not FPlaced or not FSizable then
  begin
    FPlaced := True;
    var Host: TCustomForm := Screen.ActiveCustomForm;
    if (Host = nil) or (Host = Self) or not Host.Visible or (Host.Width < Width div 2) then Host := Application.MainForm;
    if (Host <> nil) and Host.Visible and (Host.WindowState <> wsMinimized) then
    begin
      var Area := Host.Monitor.WorkareaRect;
      SetBounds(EnsureRange(Host.Left + (Host.Width - Width) div 2, Area.Left, Max(Area.Left, Area.Right - Width)),
        EnsureRange(Host.Top + (Host.Height - Height) div 2, Area.Top, Max(Area.Top, Area.Bottom - Height)), Width, Height);
    end
    else
    begin
      var Area := Screen.WorkAreaRect;
      SetBounds((Area.Left + Area.Right - Width) div 2, (Area.Top + Area.Bottom - Height) div 2, Width, Height);
    end;
  end;
  inherited;
end;

end.
