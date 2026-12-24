unit CommandPalette;

// Quick search: one field, every command of the player. Empty, it offers what
// fits the moment; typing looks through all the menus, best match first.

interface

uses Vcl.Forms, Vcl.Menus;

// Offers: shown before anything is typed. Menus: searched as a whole.
procedure ShowCommandPalette(Owner: TForm; const Offers, Menus: array of TMenuItem);

implementation

uses PlayerChrome,
  Winapi.Windows, Winapi.Messages, System.Classes, System.SysUtils, System.StrUtils, System.Types, System.Math,
  System.Generics.Collections, System.Generics.Defaults, Vcl.Controls, Vcl.ExtCtrls,
  Vcl.Graphics, Vcl.StdCtrls, Winapi.GDIPAPI, Winapi.GDIPOBJ,
  CurvedControls, PlayerDialogs, PlayerLanguage, PremiumParts, IconSets, ShortcutBoard;

type
  TCommand = record
    Item: TMenuItem;
    Name, Path, Seek: string;
    Glyph: TUiGlyph;
    Offered: Boolean;
  end;

  TCommandRow = record
    Head: string; // a heading, or
    Command: Integer;
  end;

  TCommandList = class(TCustomControl)
  private
    FRows: TArray<TCommandRow>;
    FTops: TArray<Integer>;
    FCurrent: Integer;
    FOffset, FTarget: Single;
    FGlide: TTimer;
    FGrip: Integer;
    FPointer: TPoint; // a list moving under a resting pointer chooses nothing
    function S(Value: Integer): Integer;
    function Tall: Integer;
    function Range: Integer;
    function Thumb: TRect;
    function RowAt(Y: Integer): Integer;
    procedure Glide(Sender: TObject);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    Commands: TList<TCommand>;
    OnChoose: TNotifyEvent;
    constructor Create(AOwner: TComponent); override;
    procedure Fill(const Rows: TArray<TCommandRow>);
    procedure Step(By: Integer);
    procedure ScrollTo(Value: Single);
    property Current: Integer read FCurrent;
  end;

  TCommandPalette = class(TPlayerWindow)
  private
    FSearch: TEdit;
    FList: TCommandList;
    FCommands: TList<TCommand>;
    FChosen: TMenuItem;
    FOutside: TTimer;
    FPressed: Boolean;
    procedure Filter(Sender: TObject);
    procedure Choose(Sender: TObject);
    procedure HandleKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure HandleChar(Sender: TObject; var Key: Char);
    procedure WatchOutside(Sender: TObject);
    function S(Value: Integer): Integer;
    procedure CMDragSpot(var Msg: TMessage); message CM_DRAGSPOT;
  protected
    procedure Paint; override;
    procedure DoShow; override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor CreatePalette(Owner: TForm; const Offers, Menus: array of TMenuItem);
    destructor Destroy; override;
  end;

const
  HeadHeight = 62;
  FootHeight = 42;
  RowHeight = 44;
  SectionHeight = 34;

function CommandText(Item: TMenuItem): string;
begin
  Result := Translate(Item.Caption);
  if Result <> Item.Caption then Exit;
  Result := Translate(StringReplace(StringReplace(Item.Caption, '&&', #1, [rfReplaceAll]), '&', '', [rfReplaceAll]).Replace(#1, '&'));
end;

// What the command is about, read from its name in the menus.
function GlyphFor(Item: TMenuItem): TUiGlyph;
const
  Marks: array[0..46] of record Part: string; Glyph: TUiGlyph end = (
    (Part: 'IPTV'; Glyph: ugTV), (Part: 'Preferences'; Glyph: ugSettings), (Part: 'Customize'; Glyph: ugControlBar),
    (Part: 'OpenFolder'; Glyph: ugFolder), (Part: 'OpenURL'; Glyph: ugGlobe), (Part: 'OpenCapture'; Glyph: ugCamera),
    (Part: 'ScreenCapture'; Glyph: ugScreen), (Part: 'Open'; Glyph: ugOpen), (Part: 'Recent'; Glyph: ugHistory),
    (Part: 'Convert'; Glyph: ugFilm), (Part: 'Stream'; Glyph: ugRouter), (Part: 'Record'; Glyph: ugClip),
    (Part: 'Playlist'; Glyph: ugText), (Part: 'Bookmark'; Glyph: ugStar), (Part: 'Sleep'; Glyph: ugClock),
    (Part: 'Renderer'; Glyph: ugScreen), (Part: 'Speed'; Glyph: ugJump), (Part: 'Jump'; Glyph: ugJump),
    (Part: 'Skip'; Glyph: ugJump), (Part: 'Delay'; Glyph: ugSync), (Part: 'TrackSync'; Glyph: ugSync),
    (Part: 'EQ'; Glyph: ugEqualizer), (Part: 'Equalizer'; Glyph: ugEqualizer), (Part: 'Effects'; Glyph: ugEqualizer),
    (Part: 'Snapshot'; Glyph: ugCamera), (Part: 'Thumbnail'; Glyph: ugPicture), (Part: 'Gif'; Glyph: ugPicture),
    (Part: 'Fullscreen'; Glyph: ugFullscreen), (Part: 'Aspect'; Glyph: ugCrop), (Part: 'Crop'; Glyph: ugCrop),
    (Part: 'Shader'; Glyph: ugWand), (Part: 'GPU'; Glyph: ugChip), (Part: 'Hotkeys'; Glyph: ugKeyboard),
    (Part: 'About'; Glyph: ugInfo), (Part: 'Info'; Glyph: ugInfo), (Part: 'Messages'; Glyph: ugMail),
    (Part: 'Guide'; Glyph: ugCalendar), (Part: 'Remote'; Glyph: ugServer), (Part: 'Sub'; Glyph: ugCaptions),
    (Part: 'Audio'; Glyph: ugAudio), (Part: 'Channel'; Glyph: ugAudio), (Part: 'Vol'; Glyph: ugAudio),
    (Part: 'Mute'; Glyph: ugAudio), (Part: 'Video'; Glyph: ugMovies), (Part: 'Pan'; Glyph: ugPicture),
    (Part: 'View'; Glyph: ugWindow), (Part: 'Playback'; Glyph: ugPlay));
begin
  // The item itself says more than the menu it is in.
  while Item <> nil do
  begin
    for var Mark in Marks do
      if ContainsText(Item.Name, Mark.Part) then Exit(Mark.Glyph);
    Item := Item.Parent;
  end;
  Result := ugPlay;
end;

{ TCommandList }

constructor TCommandList.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  FGrip := -1;
  FGlide := TTimer.Create(Self);
  FGlide.Enabled := False;
  FGlide.Interval := 15;
  FGlide.OnTimer := Glide;
end;

function TCommandList.S(Value: Integer): Integer;
begin
  Result := MulDiv(Value, CurrentPPI, 96);
end;

procedure TCommandList.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TCommandList.Fill(const Rows: TArray<TCommandRow>);
begin
  FRows := Rows;
  SetLength(FTops, Length(Rows) + 1);
  var Y := S(6);
  FCurrent := -1;
  for var I := 0 to High(Rows) do
  begin
    FTops[I] := Y;
    if Rows[I].Head <> '' then Inc(Y, S(SectionHeight))
    else begin Inc(Y, S(RowHeight)); if FCurrent < 0 then FCurrent := I; end;
  end;
  FTops[High(FTops)] := Y + S(6);
  FOffset := 0; FTarget := 0;
  FGlide.Enabled := False;
  GetCursorPos(FPointer);
  Invalidate;
end;

function TCommandList.Tall: Integer;
begin
  Result := 0;
  if FTops <> nil then Result := FTops[High(FTops)];
end;

function TCommandList.Range: Integer;
begin
  Result := Max(0, Tall - Height);
end;

function TCommandList.Thumb: TRect;
begin
  Result := TRect.Empty;
  if Range = 0 then Exit;
  var Rail := Height - S(12);
  var Long := Max(S(40), Rail * Height div Tall);
  var Top := S(6) + Round((Rail - Long) * FOffset / Range);
  Result := Bounds(Width - S(12), Top, S(6), Long);
  if PlayerIsArabic then Result := Bounds(S(6), Top, S(6), Long);
end;

function TCommandList.RowAt(Y: Integer): Integer;
begin
  Inc(Y, Round(FOffset));
  for Result := 0 to High(FRows) do
    if (Y >= FTops[Result]) and (Y < FTops[Result + 1]) and (FRows[Result].Head = '') then Exit;
  Result := -1;
end;

procedure TCommandList.ScrollTo(Value: Single);
begin
  FTarget := EnsureRange(Value, 0, Range);
  FGlide.Enabled := FTarget <> FOffset;
end;

procedure TCommandList.Glide(Sender: TObject);
begin
  FOffset := FOffset + (FTarget - FOffset) * 0.32;
  if Abs(FTarget - FOffset) < 0.6 then begin FOffset := FTarget; FGlide.Enabled := False; end;
  Invalidate;
end;

procedure TCommandList.Step(By: Integer);
begin
  var Next := FCurrent;
  repeat Inc(Next, By) until (Next < 0) or (Next > High(FRows)) or (FRows[Next].Head = '');
  if (Next < 0) or (Next > High(FRows)) then Exit;
  FCurrent := Next;
  var Top := FTops[Next];
  if (Next > 0) and (FRows[Next - 1].Head <> '') then Top := FTops[Next - 1];
  if Top < FTarget then ScrollTo(Top - S(6))
  else if FTops[Next + 1] > FTarget + Height then ScrollTo(FTops[Next + 1] - Height + S(6));
  Invalidate;
end;

procedure TCommandList.MouseMove(Shift: TShiftState; X, Y: Integer);
var Place: TPoint;
begin
  inherited;
  if FGrip >= 0 then
  begin
    var T := Thumb;
    FOffset := EnsureRange((Y - FGrip - S(6)) / Max(1, Height - S(12) - T.Height) * Range, 0, Range);
    FTarget := FOffset;
    Invalidate;
    Exit;
  end;
  GetCursorPos(Place);
  if Place = FPointer then Exit;
  FPointer := Place;
  var Row := RowAt(Y);
  if Row >= 0 then Cursor := crHandPoint else Cursor := crDefault;
  if (Row < 0) or (Row = FCurrent) then Exit;
  FCurrent := Row;
  Invalidate;
end;

procedure TCommandList.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var T := Thumb;
  if (Button <> mbLeft) or T.IsEmpty then Exit;
  InflateRect(T, S(8), 0);
  if (X < T.Left) or (X > T.Right) then Exit;
  FGrip := Y - T.Top;
  if (FGrip < 0) or (FGrip > T.Height) then FGrip := T.Height div 2;
  MouseCapture := True;
  MouseMove(Shift, X, Y);
end;

procedure TCommandList.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FGrip >= 0 then begin FGrip := -1; MouseCapture := False; Exit; end;
  var Row := RowAt(Y);
  if (Button <> mbLeft) or (Row < 0) then Exit;
  FCurrent := Row;
  if Assigned(OnChoose) then OnChoose(Self);
end;

procedure TCommandList.Paint;

  // Laid out from the left; mirrored for Arabic.
  function M(L, T, R, B: Integer): TRect;
  begin
    Result := Rect(L, T, R, B);
    if PlayerIsArabic then Result := Rect(Width - R, T, Width - L, B);
  end;

begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  if FRows = nil then
  begin
    var Icon := SmoothGraphics(Canvas.Handle);
    try DrawUiGlyph(Icon, ugSearch, Width / 2, Height / 2 - S(26), S(34), MakeGDIColor(DP_COLOR_SCROLL)); finally Icon.Free; end;
    DrawWords(Canvas, Translate('No matching commands'), Rect(0, Height div 2, Width, Height div 2 + S(30)), 10, DP_COLOR_MUTED, DT_CENTER);
    Exit;
  end;
  var Moved := Round(FOffset);
  for var I := 0 to High(FRows) do
  begin
    var Top := FTops[I] - Moved; var Bottom := FTops[I + 1] - Moved;
    if (Bottom < 0) or (Top > Height) then Continue;
    if FRows[I].Head <> '' then
    begin
      DrawWords(Canvas, FRows[I].Head, M(S(24), Top + S(8), Width - S(24), Top + S(SectionHeight)), 8, DP_COLOR_MUTED, Near, True);
      Continue;
    end;
    Bottom := Top + S(RowHeight);
    var Command := Commands[FRows[I].Command];
    var Chosen := I = FCurrent;
    var G := SmoothGraphics(Canvas.Handle);
    try
      if Chosen then FillRound(G, M(S(10), Top + S(1), Width - S(18), Bottom - S(1)), 9 * CurrentPPI / 96, MakeGDIColor(SelectedFill), 0);
      var Badge := M(S(20), Top + S(7), S(50), Bottom - S(7));
      FillRound(G, Badge, 8 * CurrentPPI / 96, MakeGDIColor(DP_COLOR_TEXT, IfThen(Chosen, 22, 14)), 0);
      var Ink := DP_COLOR_MUTED;
      if Chosen then Ink := DP_COLOR_ACCENT;
      DrawUiGlyph(G, Command.Glyph, (Badge.Left + Badge.Right) / 2, (Top + Bottom) / 2, S(18), MakeGDIColor(Ink));
    finally G.Free; end;
    var Right := Width - S(30);
    if Command.Item.ShortCut <> 0 then
      Right := Right - DrawKeyCaps(Canvas, KeyCaps(Command.Item.ShortCut), Right, (Top + Bottom) div 2, Width, CurrentPPI, PlayerIsArabic) - S(12);
    // The name, and where it lives in the menus.
    Canvas.Font.Name := PlayerUIFont; Canvas.Font.Style := []; Canvas.Font.Size := 10;
    var Wide := Min(Canvas.TextWidth(Command.Name) + S(4), Right - S(62));
    DrawWords(Canvas, Command.Name, M(S(62), Top, S(62) + Wide, Bottom), 10, DP_COLOR_TEXT, Near);
    if (Command.Path <> '') and (Right - S(62) - Wide > S(60)) then
      DrawWords(Canvas, Command.Path, M(S(62) + Wide + S(10), Top + S(1), Right, Bottom), 9, DP_COLOR_MUTED, Near);
  end;
  var T := Thumb;
  if not T.IsEmpty then
  begin
    var G := SmoothGraphics(Canvas.Handle);
    try FillRound(G, T, T.Width / 2, MakeGDIColor(IfThen(FGrip >= 0, DP_COLOR_TEXT, DP_COLOR_SCROLL)), 0); finally G.Free; end;
  end;
end;

{ TCommandPalette }

constructor TCommandPalette.CreatePalette(Owner: TForm; const Offers, Menus: array of TMenuItem);
var Known: TDictionary<TMenuItem, Integer>;

  procedure Collect(Item: TMenuItem; const Path: string; Offered: Boolean);
  begin
    if not Item.Enabled or not Item.Visible or (Item.Caption = '-') or (Item.Caption = '') then Exit;
    if Item.Count > 0 then
    begin
      var Inner := CommandText(Item);
      if Path <> '' then Inner := Path + ' › ' + Inner;
      for var I := 0 to Item.Count - 1 do Collect(Item.Items[I], Inner, Offered);
    end
    else if Assigned(Item.OnClick) and not Known.ContainsKey(Item) then
    begin
      var Command := Default(TCommand);
      Command.Item := Item;
      Command.Name := CommandText(Item);
      Command.Path := Path;
      Command.Seek := LowerCase(Command.Name + ' ' + Path);
      Command.Glyph := GlyphFor(Item);
      Command.Offered := Offered;
      Known.Add(Item, FCommands.Add(Command));
    end;
  end;

begin
  inherited CreateNew(Owner);
  FCommands := TList<TCommand>.Create;
  Caption := Translate('Quick search');
  Position := poDesigned;
  BorderStyle := bsNone;
  PopupMode := pmExplicit;
  PopupParent := Owner;
  KeyPreview := True;
  OnKeyDown := HandleKey;
  OnKeyPress := HandleChar;
  DoubleBuffered := True;
  StyleElements := [];
  Color := DP_COLOR_SURFACE;
  Font.Name := PlayerUIFont;
  Font.Color := DP_COLOR_TEXT;
  Known := TDictionary<TMenuItem, Integer>.Create;
  try
    for var Item in Offers do
    begin
      var Path := '';
      if (Item.Parent <> nil) and (Item.Parent.Caption <> '') then Path := CommandText(Item.Parent);
      Collect(Item, Path, True);
    end;
    for var Item in Menus do Collect(Item, '', False);
  finally Known.Free; end;

  FSearch := TEdit.Create(Self);
  FSearch.Parent := Self;
  FSearch.StyleElements := [];
  FSearch.BorderStyle := bsNone;
  FSearch.Color := DP_COLOR_SURFACE;
  FSearch.Font.Name := PlayerUIFont;
  FSearch.Font.Size := 14;
  FSearch.Font.Color := DP_COLOR_TEXT;
  if PlayerIsArabic then FSearch.BiDiMode := bdRightToLeft;
  FSearch.OnChange := Filter;

  FList := TCommandList.Create(Self);
  FList.Parent := Self;
  FList.Commands := FCommands;
  FList.OnChoose := Choose;
  FOutside := TTimer.Create(Self);
  FOutside.Interval := 40;
  FOutside.OnTimer := WatchOutside;
  FPressed := True;
  ActiveControl := FSearch;
end;

destructor TCommandPalette.Destroy;
begin
  inherited;
  FCommands.Free;
end;

function TCommandPalette.S(Value: Integer): Integer;
begin
  Result := MulDiv(Value, CurrentPPI, 96);
end;

procedure TCommandPalette.CMDragSpot(var Msg: TMessage);
begin
  Msg.Result := 1;
end;

procedure TCommandPalette.DoShow;
begin
  // The window knows the scale of its screen only now.
  var Host := TForm(Owner);
  var W := S(660); var H := S(HeadHeight + FootHeight + 8 * RowHeight + SectionHeight + 12);
  var Work := Screen.MonitorFromWindow(Host.Handle).WorkareaRect;
  W := Min(W, Work.Width - S(24)); H := Min(H, Work.Height - S(24));
  // A little above the middle, where the eyes are.
  SetBounds(EnsureRange((Host.BoundsRect.Left + Host.BoundsRect.Right - W) div 2, Work.Left, Work.Right - W),
    EnsureRange(Host.Top + (Host.Height - H) * 2 div 5, Work.Top, Work.Bottom - H), W, H);

  var EditTop := (S(HeadHeight) - S(30)) div 2;
  if PlayerIsArabic then FSearch.SetBounds(S(70), EditTop, ClientWidth - S(70 + 56), S(30))
  else FSearch.SetBounds(S(56), EditTop, ClientWidth - S(56 + 70), S(30));
  FList.SetBounds(S(1), S(HeadHeight), ClientWidth - S(2), ClientHeight - S(HeadHeight + FootHeight));
  var Prompt := Translate('Search every command');
  SendMessage(FSearch.Handle, $1501 {EM_SETCUEBANNER}, 1, LPARAM(PChar(Prompt)));
  Filter(nil);
  EnableDwmRoundedCorners(Handle);
  ApplyWindowDrag(Self);
  inherited;
end;

// A press anywhere else puts the search away.
procedure TCommandPalette.WatchOutside(Sender: TObject);
begin
  var Down := GetAsyncKeyState(VK_LBUTTON) < 0;
  if Down and not FPressed and not BoundsRect.Contains(Mouse.CursorPos) then ModalResult := mrCancel;
  FPressed := Down;
end;

procedure TCommandPalette.Paint;

  function M(L, T, R, B: Integer): TRect;
  begin
    Result := Rect(L, T, R, B);
    if PlayerIsArabic then Result := Rect(ClientWidth - R, T, ClientWidth - L, B);
  end;

begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  var FootTop := ClientHeight - S(FootHeight);
  Canvas.Brush.Color := DP_COLOR_ELEVATED;
  Canvas.FillRect(Rect(0, FootTop, ClientWidth, ClientHeight));
  Canvas.Brush.Color := DP_COLOR_BORDER;
  Canvas.FillRect(Rect(0, S(HeadHeight) - 1, ClientWidth, S(HeadHeight)));
  Canvas.FillRect(Rect(0, FootTop, ClientWidth, FootTop + 1));
  var Glass := M(S(20), 0, S(44), S(HeadHeight));
  var G := SmoothGraphics(Canvas.Handle);
  try DrawUiGlyph(G, ugSearch, (Glass.Left + Glass.Right) / 2, S(HeadHeight) / 2, S(22), MakeGDIColor(DP_COLOR_ACCENT)); finally G.Free; end;
  DrawKeyCaps(Canvas, ['Esc'], ClientWidth - S(20), S(HeadHeight) div 2, ClientWidth, CurrentPPI, PlayerIsArabic);
  // What the keys do.
  var Right := ClientWidth - S(20); var Middle := FootTop + S(FootHeight) div 2;
  for var Part in [1, 0] do
  begin
    var Word := Translate(IfThen(Part = 0, 'Choose', 'Open'));
    Canvas.Font.Name := PlayerUIFont; Canvas.Font.Size := 9; Canvas.Font.Style := [];
    var Wide := Canvas.TextWidth(Word) + S(4);
    DrawWords(Canvas, Word, M(Right - Wide, FootTop, Right, ClientHeight), 9, DP_COLOR_MUTED, DT_CENTER);
    Right := Right - Wide - S(6);
    if Part = 0 then Right := Right - DrawKeyCaps(Canvas, ['↑', '↓'], Right, Middle, ClientWidth, CurrentPPI, PlayerIsArabic) - S(18)
    else Right := Right - DrawKeyCaps(Canvas, ['Enter'], Right, Middle, ClientWidth, CurrentPPI, PlayerIsArabic) - S(18);
  end;
  DrawWords(Canvas, 'VLC Modern', M(S(22), FootTop, S(200), ClientHeight), 9, DP_COLOR_MUTED, IfThen(PlayerIsArabic, DT_RIGHT, DT_LEFT), True);
end;

function TCommandPalette.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  FList.ScrollTo(FList.FTarget - WheelDelta / 120 * S(RowHeight) * 2);
  Result := True;
end;

procedure TCommandPalette.Filter(Sender: TObject);
var Rows: TList<TCommandRow>;

  procedure Add(const Head: string; Command: Integer);
  begin
    var Row: TCommandRow;
    Row.Head := Head; Row.Command := Command;
    Rows.Add(Row);
  end;

begin
  var Query := LowerCase(Trim(FSearch.Text));
  Rows := TList<TCommandRow>.Create;
  try
    if Query = '' then
    begin
      Add(Translate('Suggested'), -1);
      for var I := 0 to FCommands.Count - 1 do
        if FCommands[I].Offered then Add('', I);
      var Section := '';
      for var I := 0 to FCommands.Count - 1 do
        if not FCommands[I].Offered then
        begin
          var Main := FCommands[I].Path;
          if Pos(' › ', Main) > 0 then Main := Copy(Main, 1, Pos(' › ', Main) - 1);
          if Main <> Section then begin Section := Main; Add(Main, -1); end;
          Add('', I);
        end;
    end
    else
    begin
      // Every typed word must be there; a name that begins with them comes first.
      var Words := Query.Split([' '], TStringSplitOptions.ExcludeEmpty);
      var Found := TList<TPair<Integer, Integer>>.Create;
      try
        for var I := 0 to FCommands.Count - 1 do
        begin
          var Name := LowerCase(FCommands[I].Name);
          var All := True;
          for var Word in Words do if Pos(Word, FCommands[I].Seek) = 0 then All := False;
          if not All then Continue;
          var Rank := 3;
          if StartsStr(Query, Name) then Rank := 0
          else if Pos(' ' + Query, Name) > 0 then Rank := 1
          else if Pos(Query, Name) > 0 then Rank := 2;
          Found.Add(TPair<Integer, Integer>.Create(Rank * 10000 + I, I));
        end;
        Found.Sort(TComparer<TPair<Integer, Integer>>.Construct(
          function(const A, B: TPair<Integer, Integer>): Integer begin Result := A.Key - B.Key; end));
        for var Hit in Found do Add('', Hit.Value);
      finally Found.Free; end;
    end;
    FList.Fill(Rows.ToArray);
  finally Rows.Free; end;
end;

procedure TCommandPalette.Choose(Sender: TObject);
begin
  if FList.Current < 0 then Exit;
  FChosen := FCommands[FList.FRows[FList.Current].Command].Item;
  ModalResult := mrOk;
end;

procedure TCommandPalette.HandleChar(Sender: TObject; var Key: Char);
begin
  if (Key = #13) or (Key = #27) then Key := #0; // no beep
end;

procedure TCommandPalette.HandleKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_ESCAPE: ModalResult := mrCancel;
    VK_RETURN: Choose(Sender);
    VK_UP: FList.Step(-1);
    VK_DOWN: FList.Step(1);
    VK_PRIOR: for var I := 1 to 6 do FList.Step(-1);
    VK_NEXT: for var I := 1 to 6 do FList.Step(1);
  else
    Exit;
  end;
  Key := 0;
end;

procedure ShowCommandPalette(Owner: TForm; const Offers, Menus: array of TMenuItem);
var
  Palette: TCommandPalette;
  Chosen: TMenuItem;
begin
  Chosen := nil;
  Palette := TCommandPalette.CreatePalette(Owner, Offers, Menus);
  try
    if Palette.ShowModal = mrOk then Chosen := Palette.FChosen;
  finally
    Palette.Free;
  end;
  if Assigned(Chosen) then Chosen.Click;
end;

end.
