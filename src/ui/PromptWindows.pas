unit PromptWindows;

// The short windows of the player: one quiet surface without a title bar or a
// band of buttons. A question stands in the middle under its sign and is
// answered by wide buttons of equal size; a choice is a row pressed once.

interface

uses Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types, Vcl.Forms, Vcl.Controls,
  Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Graphics, Winapi.GDIPAPI, Winapi.GDIPOBJ, SheetWindow, CurvedControls, PremiumParts, IconSets;

type
  TPromptTone = (ptPlain, ptDanger, ptCaution);

  TPromptWindow = class(TSheetWindow)
  protected
    procedure AddTitle; // named like every window; without it a question names itself
    // As wide as their words, the main one last: at the end of a named window,
    // in the middle of a question, where everything stands in the middle.
    procedure Answers(Y: Integer; const Buttons: array of TPlayerTextButton);
    function Answer(const Words: string; Main: Boolean; Outcome: TModalResult): TPlayerTextButton;
    function Tall(const Text: string; Points, Wide: Integer; Bold: Boolean = False): Integer;
    procedure Passage(Canvas: TCanvas; const Text: string; const R: TRect; Points: Integer; Colour: TColor;
      Bold: Boolean = False; Middle: Boolean = True);
    procedure DrawEmblem(Canvas: TCanvas; Glyph: TUiGlyph; Y: Integer; Tone: TPromptTone = ptPlain);
    procedure DrawSheet(Canvas: TCanvas); override;
    function EnterPressed: Boolean; virtual;
    procedure CMDialogKey(var Msg: TCMDialogKey); message CM_DIALOGKEY;
  public
    constructor CreatePrompt(AOwner: TComponent; const Title: string; Wide: Integer);
  end;

  TOption = record
    Text, Note: string;
    Glyph: TUiGlyph;
    Danger, Removable: Boolean;
    Index: Integer;
  end;

  // Rows that answer one press, each a soft card of its own.
  TOptionList = class(TCustomControl)
  private
    FOptions: TArray<TOption>;
    FLit: TArray<Single>;
    FHot, FBin, FGrip: Integer;
    FAt, FTarget: Single;
    FMotion: TTimer;
    FAlike: Boolean; // one sign for all of them says nothing: none is drawn
    FOnChoose, FOnRemove: TProc<Integer>;
    function S(Value: Single): Integer;
    function RowRect(Index: Integer): TRect;
    function RowAt(X, Y: Integer): Integer;
    function OnBin(X: Integer): Boolean;
    function Limit: Integer;
    procedure Heat(Index: Integer; Reveal: Boolean);
    procedure ScrollTo(Value: Single);
    procedure Tick(Sender: TObject);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Fill(const Options: TArray<TOption>);
    function Travel(Key: Word): Boolean; // the arrow keys, also from the search field
    function ChooseHot: Boolean;
    property Hot: Integer read FHot;
    property OnChoose: TProc<Integer> read FOnChoose write FOnChoose;
    property OnRemove: TProc<Integer> read FOnRemove write FOnRemove;
  end;

function OptionOf(const Text: string; Glyph: TUiGlyph; Index: Integer; const Note: string = ''): TOption;
procedure ShowNote(const Text: string);
function AskNote(const Title, Text: string; Glyph: TUiGlyph; const Yes, No: string; Tone: TPromptTone): Boolean;
function AskWords(const Title, Prompt: string; Glyph: TUiGlyph; var Value: string; LeftToRight, Secret: Boolean): Boolean;
function AskResume(const Name, Position: string; Share: Single): Boolean;
function AskTags(const Title, FileName, Picture: string; const Labels: TArray<string>; var Values: TArray<string>): Boolean;
// -1 when nothing was chosen; Removed: the bin of the row was pressed.
function ChooseOption(const Title: string; const Options: TArray<TOption>; out Removed: Boolean): Integer;
// What the computer does and when, as the owner of the window wrote it.
function AskPower(const Title: string; const Actions: TArray<string>; out Action: Integer; out When: string): Boolean;

implementation

uses System.Math, System.StrUtils, System.DateUtils, PlayerLanguage;

const
  Side = 24;       // the free edge of the surface
  AnswerHigh = AnswerHeight;
  RowPitch = 54; RowHigh = 48;

function ToneColour(Tone: TPromptTone): TColor;
begin
  case Tone of
    ptDanger: Result := CloseButtonRed;
    ptCaution: Result := $0045B4F5;
  else Result := DP_COLOR_ACCENT; end;
end;

{ TPromptWindow }

constructor TPromptWindow.CreatePrompt(AOwner: TComponent; const Title: string; Wide: Integer);
begin
  Bare := True;
  CreateSheet(AOwner, Title, Wide);
end;

procedure TPromptWindow.AddTitle;
begin Bare := False; end;

function TPromptWindow.EnterPressed: Boolean;
begin Result := False; end;

procedure TPromptWindow.CMDialogKey(var Msg: TCMDialogKey);
begin
  if (Msg.CharCode = VK_RETURN) and EnterPressed then begin Msg.Result := 1; Exit; end;
  inherited;
end;

function TPromptWindow.Answer(const Words: string; Main: Boolean; Outcome: TModalResult): TPlayerTextButton;
begin
  Result := NewButton(Words, nil);
  Result.ModalResult := Outcome;
  if Main then Result.Default := True;
end;

procedure TPromptWindow.Answers(Y: Integer; const Buttons: array of TPlayerTextButton);
begin
  var Count := 0;
  for var Button in Buttons do Inc(Count, Ord((Button <> nil) and Button.Visible));
  if Count = 0 then Exit;
  var Wide := AnswerWidth(Buttons);
  if Bare then Wide := Max(Wide, 120);
  var All := Count * Wide + (Count - 1) * AnswerGap;
  var X := FWide - Side - All;
  if Bare then X := (FWide - All) div 2;
  for var Button in Buttons do
    if (Button <> nil) and Button.Visible then
    begin
      Place(Button, X, Y, Wide, AnswerHigh);
      Inc(X, Wide + AnswerGap);
    end;
end;

function TPromptWindow.Tall(const Text: string; Points, Wide: Integer; Bold: Boolean): Integer;
begin
  if Text = '' then Exit(0);
  var R := Rect(0, 0, S(Wide), 0);
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := Points;
  if Bold then Canvas.Font.Style := [fsBold] else Canvas.Font.Style := [];
  DrawText(Canvas.Handle, PChar(Text), Length(Text), R, DT_WORDBREAK or DT_NOPREFIX or DT_EDITCONTROL or DT_CALCRECT);
  Result := MulDiv(R.Height, 96, CurrentPPI) + 2;
end;

procedure TPromptWindow.Passage(Canvas: TCanvas; const Text: string; const R: TRect; Points: Integer; Colour: TColor; Bold, Middle: Boolean);
begin
  var Area := R;
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := Points;
  if Bold then Canvas.Font.Style := [fsBold] else Canvas.Font.Style := [];
  Canvas.Font.Color := Colour;
  Canvas.Brush.Style := bsClear;
  var Flags: Cardinal := DT_WORDBREAK or DT_NOPREFIX or DT_EDITCONTROL or DT_END_ELLIPSIS;
  if Middle then Flags := Flags or DT_CENTER else if PlayerIsArabic then Flags := Flags or DT_RIGHT;
  if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
  DrawText(Canvas.Handle, PChar(Text), Length(Text), Area, Flags);
end;

procedure TPromptWindow.DrawEmblem(Canvas: TCanvas; Glyph: TUiGlyph; Y: Integer; Tone: TPromptTone);
begin
  var U: Single := CurrentPPI / 96;
  var Colour := ToneColour(Tone);
  var X: Single := FSheet.Width / 2;
  var Middle: Single := (Y + 34) * U;
  var G := SmoothGraphics(Canvas.Handle);
  var Outer := TGPSolidBrush.Create(MakeGDIColor(Colour, 18));
  var Inner := TGPSolidBrush.Create(MakeGDIColor(Colour, 30));
  try
    G.FillEllipse(Outer, X - 34 * U, Middle - 34 * U, 68 * U, 68 * U);
    G.FillEllipse(Inner, X - 25 * U, Middle - 25 * U, 50 * U, 50 * U);
    DrawUiGlyph(G, Glyph, X, Middle, 25 * U, MakeGDIColor(Colour));
  finally Inner.Free; Outer.Free; G.Free; end;
end;

procedure TPromptWindow.DrawSheet(Canvas: TCanvas);
begin
  if not Bare then Exit;
  // Windows 11 draws the edge itself; before it the surface needs one.
  if TOSVersion.Check(10) and (TOSVersion.Build >= 22000) then Exit;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_BORDER;
  Canvas.FrameRect(FSheet.ClientRect);
end;

{ TOptionList }

function OptionOf(const Text: string; Glyph: TUiGlyph; Index: Integer; const Note: string): TOption;
begin
  Result := Default(TOption);
  Result.Text := Text; Result.Glyph := Glyph; Result.Index := Index; Result.Note := Note;
  Result.Danger := Glyph = ugDelete;
end;

constructor TOptionList.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FHot := -1; FBin := -1; FGrip := -1;
  FMotion := TTimer.Create(Self);
  FMotion.Enabled := False;
  FMotion.Interval := 15;
  FMotion.OnTimer := Tick;
end;

function TOptionList.S(Value: Single): Integer;
begin Result := Round(Value * CurrentPPI / 96); end;

procedure TOptionList.Fill(const Options: TArray<TOption>);
begin
  FOptions := Options;
  FLit := nil;
  SetLength(FLit, Length(Options));
  FAlike := Length(Options) > 1;
  for var Option in Options do FAlike := FAlike and (Option.Glyph = Options[0].Glyph) and (Option.Note = '');
  FHot := -1; FBin := -1; FAt := 0; FTarget := 0;
  Invalidate;
end;

function TOptionList.Limit: Integer;
begin
  Result := S(Length(FOptions) * RowPitch - (RowPitch - RowHigh)) - Height;
  if Result <= 4 then Result := 0; // only rounding
end;

function TOptionList.RowRect(Index: Integer): TRect;
begin
  var Top := S(Index * RowPitch) - Round(FAt);
  Result := Rect(0, Top, Width, Top + S(RowHigh));
  if Limit > 0 then
    if PlayerIsArabic then Result.Left := S(12) else Result.Right := Width - S(12);
end;

function TOptionList.RowAt(X, Y: Integer): Integer;
begin
  Result := Trunc((Y + FAt) / S(RowPitch));
  if (Y < 0) or (Y >= Height) or (Result > High(FOptions)) or not RowRect(Result).Contains(Point(X, Y)) then Result := -1;
end;

function TOptionList.OnBin(X: Integer): Boolean;
begin
  var R := RowRect(0);
  if PlayerIsArabic then Result := X < R.Left + S(50) else Result := X >= R.Right - S(50);
end;

procedure TOptionList.Heat(Index: Integer; Reveal: Boolean);
begin
  FHot := Index;
  FMotion.Enabled := True;
  if Reveal and (Index >= 0) then
  begin
    if S(Index * RowPitch) < FTarget then ScrollTo(S(Index * RowPitch))
    else if S(Index * RowPitch + RowHigh) > FTarget + Height then ScrollTo(S(Index * RowPitch + RowHigh) - Height);
  end;
end;

procedure TOptionList.ScrollTo(Value: Single);
begin
  FTarget := EnsureRange(Value, 0, Limit);
  FMotion.Enabled := True;
end;

procedure TOptionList.Tick(Sender: TObject);
begin
  var More := False;
  for var I := 0 to High(FLit) do
  begin
    var Goal: Single := Ord(I = FHot);
    if FLit[I] = Goal then Continue;
    FLit[I] := FLit[I] + (Goal - FLit[I]) * 0.3;
    if Abs(Goal - FLit[I]) < 0.02 then FLit[I] := Goal else More := True;
  end;
  if FAt <> FTarget then
  begin
    FAt := FAt + (FTarget - FAt) * 0.28;
    if Abs(FTarget - FAt) < 0.6 then FAt := FTarget else More := True;
  end;
  FMotion.Enabled := More;
  Invalidate;
end;

procedure TOptionList.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TOptionList.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result := DLGC_WANTARROWS; end;

procedure TOptionList.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FBin := -1;
  if FGrip < 0 then Heat(-1, False);
end;

procedure TOptionList.Paint;
begin
  var U: Single := CurrentPPI / 96;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  for var I := 0 to High(FOptions) do
  begin
    var R := RowRect(I);
    if (R.Bottom <= 0) or (R.Top >= Height) then Continue;
    var Wide := R.Right;
    var Edge := R.Left;
    var Mirror := function(L, Rt: Integer): TRect
      begin
        Result := Rect(Edge + L, R.Top, Edge + Rt, R.Bottom);
        if PlayerIsArabic then Result := Rect(Wide - Rt, R.Top, Wide - L, R.Bottom);
      end;
    var Whole := R.Width;
    var Option := FOptions[I];
    var Colour := DP_COLOR_ACCENT;
    if Option.Danger then Colour := CloseButtonRed;
    var Tile := Mirror(S(8), S(40));
    Tile.Top := R.Top + S(8); Tile.Bottom := Tile.Top + S(32);
    var Far := Mirror(Whole - S(40), Whole - S(10));
    var FarX: Single := (Far.Left + Far.Right) / 2; var FarY: Single := (R.Top + R.Bottom) / 2;
    var G := SmoothGraphics(Canvas.Handle);
    try
      FillRound(G, R, 12 * U, MakeGDIColor(MixColor(DP_COLOR_ELEVATED, DP_COLOR_HOVER, FLit[I])), CardLine);
      if not FAlike then
      begin
        FillRound(G, Tile, 9 * U, MakeGDIColor(Colour, 26), 0);
        DrawUiGlyph(G, Option.Glyph, (Tile.Left + Tile.Right) / 2, FarY, 18 * U, MakeGDIColor(Colour));
      end;
      if Option.Removable then
      begin
        var Ink := DP_COLOR_MUTED;
        if FBin = I then
        begin
          FillRound(G, Rect(Round(FarX) - S(15), Round(FarY) - S(15), Round(FarX) + S(15), Round(FarY) + S(15)), 9 * U, MakeGDIColor(CloseButtonRed, 40), 0);
          Ink := CloseButtonRed;
        end;
        DrawUiGlyph(G, ugDelete, FarX, FarY, 17 * U, MakeGDIColor(Ink));
      end
      else
      begin
        var Way: Single := 1;
        if PlayerIsArabic then Way := -1;
        var Pen := TGPPen.Create(MakeGDIColor(MixColor(DP_COLOR_MUTED, DP_COLOR_TEXT, FLit[I]), Round(110 + 145 * FLit[I])), 1.5 * U);
        try
          Pen.SetStartCap(LineCapRound); Pen.SetEndCap(LineCapRound); Pen.SetLineJoin(LineJoinRound);
          var Shift: Single := FarX + Way * 2 * FLit[I] * U;
          var Points: array[0..2] of TGPPointF;
          Points[0] := MakePoint(Shift - Way * 2.2 * U, FarY - 4.4 * U);
          Points[1] := MakePoint(Shift + Way * 2.2 * U, FarY);
          Points[2] := MakePoint(Shift - Way * 2.2 * U, FarY + 4.4 * U);
          G.DrawLines(Pen, PGPPointF(@Points), 3);
        finally Pen.Free; end;
      end;
    finally G.Free; end;
    var From := S(52);
    if FAlike then From := S(18);
    var Words := Mirror(From, Whole - S(48));
    if Option.Note <> '' then
    begin
      var Low := Words;
      Words.Bottom := R.Top + S(27); Words.Top := R.Top + S(6);
      Low.Top := R.Top + S(25); Low.Bottom := R.Top + S(43);
      DrawWords(Canvas, Option.Note, Low, 8, DP_COLOR_MUTED, Near);
    end;
    DrawWords(Canvas, Option.Text, Words, 10, DP_COLOR_TEXT, Near);
  end;
  if Limit > 0 then
  begin
    var High_ := Max(S(28), Round(Height * Height / (Height + Limit)));
    var Top := Round((Height - High_) * FAt / Limit);
    var X := Width - S(4);
    if PlayerIsArabic then X := 0;
    var G := SmoothGraphics(Canvas.Handle);
    try FillRound(G, Rect(X, Top, X + S(4), Top + High_), S(4) / 2, MakeGDIColor(DP_COLOR_SCROLL, IfThen(FGrip >= 0, 255, 150)), 0); finally G.Free; end;
  end;
end;

procedure TOptionList.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FGrip >= 0 then
  begin
    var High_ := Max(S(28), Round(Height * Height / (Height + Limit)));
    ScrollTo((Y - High_ / 2) * Limit / Max(1, Height - High_));
    Exit;
  end;
  var Row := RowAt(X, Y);
  var Bin := -1;
  if (Row >= 0) and FOptions[Row].Removable and OnBin(X) then Bin := Row;
  if (Row <> FHot) or (Bin <> FBin) then begin FBin := Bin; Heat(Row, False); end;
end;

procedure TOptionList.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  var OnRail := X >= Width - S(10);
  if PlayerIsArabic then OnRail := X < S(10);
  if (Limit > 0) and OnRail then begin FGrip := Y; MouseMove(Shift, X, Y); end;
end;

procedure TOptionList.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if FGrip >= 0 then
  begin
    FGrip := -1;
    ScrollTo(Round(FTarget / S(RowPitch)) * S(RowPitch));
    Exit;
  end;
  var Row := RowAt(X, Y);
  if Row < 0 then Exit;
  if FOptions[Row].Removable and OnBin(X) then
  begin
    if Assigned(FOnRemove) then FOnRemove(FOptions[Row].Index);
  end
  else if Assigned(FOnChoose) then FOnChoose(FOptions[Row].Index);
end;

function TOptionList.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  ScrollTo((Round(FTarget / S(RowPitch)) - Sign(WheelDelta) * 2) * S(RowPitch));
  Result := True;
end;

function TOptionList.Travel(Key: Word): Boolean;
begin
  Result := (FOptions <> nil) and (Key in [VK_UP, VK_DOWN, VK_PRIOR, VK_NEXT, VK_HOME, VK_END]);
  if not Result then Exit;
  var Page := Max(1, Height div S(RowPitch));
  var To_ := FHot;
  case Key of
    VK_UP: Dec(To_);
    VK_DOWN: Inc(To_);
    VK_PRIOR: Dec(To_, Page);
    VK_NEXT: Inc(To_, Page);
    VK_HOME: To_ := 0;
    VK_END: To_ := High(FOptions);
  end;
  FBin := -1;
  Heat(EnsureRange(To_, 0, High(FOptions)), True);
end;

procedure TOptionList.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if Travel(Key) then begin Key := 0; Exit; end;
  if Key in [VK_SPACE, VK_RETURN] then ChooseHot
  else if (Key = VK_DELETE) and (FHot >= 0) and FOptions[FHot].Removable and Assigned(FOnRemove) then FOnRemove(FOptions[FHot].Index);
end;

function TOptionList.ChooseHot: Boolean;
begin
  Result := (FHot >= 0) and (FHot <= High(FOptions)) and Assigned(FOnChoose);
  if Result then FOnChoose(FOptions[FHot].Index);
end;

{ A question, a message, a few words to write }

type
  TNoteWindow = class(TPromptWindow)
  private
    FHead, FText: string;
    FGlyph: TUiGlyph;
    FTone: TPromptTone;
    FEdit: TEdit;
    FYes, FNo: TPlayerTextButton;
    FHeadHigh, FTextHigh: Integer;
    FMiddle: Boolean;
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    constructor CreateNote(const Title, Head, Text: string; Glyph: TUiGlyph; Tone: TPromptTone; const Yes, No: string);
  end;

constructor TNoteWindow.CreateNote(const Title, Head, Text: string; Glyph: TUiGlyph; Tone: TPromptTone; const Yes, No: string);
begin
  CreatePrompt(Application, Title, 400);
  if Length(Text) > 420 then FWide := 560 else if Length(Text) > 220 then FWide := 460;
  FHead := Head; FText := Text; FGlyph := Glyph; FTone := Tone;
  if No <> '' then FNo := Answer(No, False, mrCancel);
  FYes := Answer(Yes, True, mrOk);
  if Tone = ptDanger then FYes.Danger := True;
end;

function TNoteWindow.Arrange: Integer;
begin
  var Wide := FWide - 2 * Side - 8;
  FHeadHigh := Tall(FHead, 13, Wide, True);
  FTextHigh := Tall(FText, 10, Wide);
  FMiddle := FTextHigh <= 84; // a long text is read from its edge
  Result := 28 + 68 + 16;
  if FHead <> '' then Inc(Result, FHeadHigh + 6);
  if FText <> '' then Inc(Result, FTextHigh);
  if FEdit <> nil then
  begin
    Inc(Result, 14);
    Place(FEdit, Side, Result, FWide - 2 * Side, 44);
    Inc(Result, 44);
  end;
  Inc(Result, 24);
  Answers(Result, [FNo, FYes]);
  Inc(Result, AnswerHigh + Side);
end;

procedure TNoteWindow.DrawSheet(Canvas: TCanvas);
begin
  inherited;
  DrawEmblem(Canvas, FGlyph, 28, FTone);
  var Y := 28 + 68 + 16;
  if FHead <> '' then
  begin
    Passage(Canvas, FHead, Spot(Side + 4, Y, FWide - 2 * Side - 8, FHeadHigh + 4), 13, DP_COLOR_TEXT, True);
    Inc(Y, FHeadHigh + 6);
  end;
  if FText = '' then Exit;
  var Colour := DP_COLOR_MUTED;
  if FHead = '' then Colour := DP_COLOR_TEXT;
  Passage(Canvas, FText, Spot(Side + 4, Y, FWide - 2 * Side - 8, FTextHigh + 4), 10, Colour, False, FMiddle);
end;

procedure ShowNote(const Text: string);
begin
  var Plain := LowerCase(SourceOf(Text));
  var Glyph := ugInfo; var Tone := ptPlain;
  for var Word in ['could not', 'failed', 'cannot', 'error', 'invalid', 'not available', 'unable', #$062A#$0639#$0630#$0631, #$0641#$0634#$0644] do
    if Plain.Contains(Word) then begin Glyph := ugWarning; Tone := ptCaution; Break; end;
  var Head := ''; var Body := Text;
  if (Length(Text) <= 64) and (Pos(#10, Text) = 0) then begin Head := Text; Body := ''; end;
  var Dialog := TNoteWindow.CreateNote('VLC Modern', Head, Body, Glyph, Tone, 'OK', '');
  try Dialog.Dress([]); Dialog.ShowModal; finally Dialog.Free; end;
end;

function AskNote(const Title, Text: string; Glyph: TUiGlyph; const Yes, No: string; Tone: TPromptTone): Boolean;
begin
  var Dialog := TNoteWindow.CreateNote(Title, Title, Text, Glyph, Tone, Yes, No);
  try Dialog.Dress([]); Result := Dialog.ShowModal = mrOk; finally Dialog.Free; end;
end;

function AskWords(const Title, Prompt: string; Glyph: TUiGlyph; var Value: string; LeftToRight, Secret: Boolean): Boolean;
begin
  var Text := Prompt;
  if SameText(Text, Title) then Text := '';
  var Dialog := TNoteWindow.CreateNote(Title, Title, Text, Glyph, ptPlain, 'OK', 'Cancel');
  try
    Dialog.FEdit := Dialog.NewEdit(Value, LeftToRight);
    if Secret then Dialog.FEdit.PasswordChar := '*';
    Dialog.FEdit.TabOrder := 0;
    Dialog.Dress([]);
    Dialog.ActiveControl := Dialog.FEdit;
    Result := Dialog.ShowModal = mrOk;
    if Result then Value := Dialog.FEdit.Text;
  finally Dialog.Free; end;
end;

{ Where the film was left }

type
  TResumeWindow = class(TPromptWindow)
  private
    FName, FTime: string;
    FShare: Single;
    FYes, FNo: TPlayerTextButton;
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  end;

function TResumeWindow.Arrange: Integer;
begin
  Answers(226, [FNo, FYes]);
  Result := 226 + AnswerHigh + Side;
end;

procedure TResumeWindow.DrawSheet(Canvas: TCanvas);
begin
  inherited;
  DrawEmblem(Canvas, ugPlay, 26);
  var Wide := FWide - 2 * Side;
  DrawWords(Canvas, FTime, Spot(Side, 102, Wide, 46), 24, DP_COLOR_TEXT, DT_CENTER, True, True);
  DrawWords(Canvas, FName, Spot(Side, 150, Wide, 22), 10, DP_COLOR_MUTED, DT_CENTER);
  var U: Single := CurrentPPI / 96;
  var Line := Spot(Side + 30, 192, Wide - 60, 5);
  var G := SmoothGraphics(Canvas.Handle);
  try
    FillRound(G, Line, 2.5 * U, MakeGDIColor(DP_COLOR_TEXT, 26), 0);
    // A film runs from left to right in every language.
    Line.Width := Max(Line.Height, Round(Line.Width * EnsureRange(FShare, 0, 1)));
    if FShare > 0 then FillRound(G, Line, 2.5 * U, MakeGDIColor(DP_COLOR_ACCENT), 0);
  finally G.Free; end;
end;

function AskResume(const Name, Position: string; Share: Single): Boolean;
begin
  var Dialog := TResumeWindow.CreatePrompt(Application, Translate('Resume playback'), 400);
  try
    Dialog.FName := Name;
    if Name = '' then Dialog.FName := Translate('Resume playback');
    Dialog.FTime := Position;
    Dialog.FShare := Share;
    Dialog.FNo := Dialog.Answer('Start over', False, mrCancel);
    Dialog.FNo.UseGlyph(ugReset);
    Dialog.FYes := Dialog.Answer('Resume', True, mrOk);
    Dialog.FYes.UseGlyph(ugPlaySolid);
    Dialog.Dress([]);
    Dialog.ActiveControl := Dialog.FYes;
    Result := Dialog.ShowModal = mrOk;
  finally Dialog.Free; end;
end;

{ The names inside a file }

type
  TTagWindow = class(TPromptWindow)
  private
    FFile: string;
    FCover: TGPBitmap;
    FLabels: TArray<string>;
    FEdits: TArray<TEdit>;
    FYes, FNo: TPlayerTextButton;
    function FieldSpot(Index: Integer): TRect;
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    destructor Destroy; override;
  end;

destructor TTagWindow.Destroy;
begin
  FCover.Free;
  inherited;
end;

// The first beside the picture, then two and three in a row (design units).
function TTagWindow.FieldSpot(Index: Integer): TRect;
begin
  var Whole := FWide - 2 * Side;
  if Index = 0 then Exit(Bounds(Side + 168, 130, Whole - 168, 42));
  var Count := 2; var Place := Index - 1; var Y := 212;
  if Index > 2 then begin Count := 3; Place := (Index - 3) mod 3; Y := 286 + 74 * ((Index - 3) div 3); end;
  var Wide := (Whole - (Count - 1) * 12) div Count;
  Result := Bounds(Side + Place * (Wide + 12), Y, Wide, 42);
end;

function TTagWindow.Arrange: Integer;
begin
  Result := 0;
  for var I := 0 to High(FEdits) do
  begin
    var R := FieldSpot(I);
    Place(FEdits[I], R.Left, R.Top, R.Width, R.Height);
    Result := R.Bottom;
  end;
  Inc(Result, 26);
  Answers(Result, [FNo, FYes]);
  Inc(Result, AnswerHigh + Side);
end;

procedure TTagWindow.DrawSheet(Canvas: TCanvas);
begin
  inherited;
  var U: Single := CurrentPPI / 96;
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  var R := Spot(Side, Side, 148, 148);
  var G := SmoothGraphics(Canvas.Handle);
  try
    if FCover <> nil then
    begin
      var Path := TGPGraphicsPath.Create;
      var Brush := TGPTextureBrush.Create(FCover, WrapModeTileFlipXY);
      try
        var Scale: Single := Max(R.Width / FCover.GetWidth, R.Height / FCover.GetHeight);
        Brush.ScaleTransform(Scale, Scale);
        Brush.TranslateTransform(R.Left - (FCover.GetWidth * Scale - R.Width) / 2, R.Top - (FCover.GetHeight * Scale - R.Height) / 2, MatrixOrderAppend);
        RoundShape(Path, R, 14 * U, False);
        G.FillPath(Brush, Path);
      finally Brush.Free; Path.Free; end;
    end
    else
    begin
      FillRound(G, R, 14 * U, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
      DrawUiGlyph(G, GlyphOfFile(FFile), (R.Left + R.Right) / 2, (R.Top + R.Bottom) / 2, 50 * U, MakeGDIColor(DP_COLOR_ACCENT));
    end;
  finally G.Free; end;
  DrawWords(Canvas, ChangeFileExt(FFile, ''), Spot(Side + 168, 24, FWide - 2 * Side - 168, 30), 13, DP_COLOR_TEXT, Near, True);
  DrawWords(Canvas, UpperCase(Copy(ExtractFileExt(FFile), 2, 9)), Spot(Side + 168, 54, FWide - 2 * Side - 168, 22), 9, DP_COLOR_MUTED, Near);
  for var I := 0 to High(FLabels) do
  begin
    var Field := FieldSpot(I);
    DrawWords(Canvas, FLabels[I], Spot(Field.Left + 2, Field.Top - 24, Field.Width - 4, 20), 9, DP_COLOR_MUTED, Near);
  end;
end;

function AskTags(const Title, FileName, Picture: string; const Labels: TArray<string>; var Values: TArray<string>): Boolean;
begin
  if Labels = nil then Exit(False);
  SetLength(Values, Length(Labels));
  var Dialog := TTagWindow.CreatePrompt(Application, Title, 620);
  try
    Dialog.FFile := FileName;
    Dialog.FLabels := Labels;
    if (Picture <> '') and FileExists(Picture) then
    begin
      Dialog.FCover := TGPBitmap.Create(Picture);
      if (Dialog.FCover.GetLastStatus <> Ok) or (Dialog.FCover.GetWidth = 0) then FreeAndNil(Dialog.FCover);
    end;
    for var Value in Values do Dialog.FEdits := Dialog.FEdits + [Dialog.NewEdit(Value, False)];
    Dialog.FNo := Dialog.Answer('Cancel', False, mrCancel);
    Dialog.FYes := Dialog.Answer('Save', True, mrOk);
    Dialog.AddTitle;
    Dialog.Dress([]);
    Dialog.ActiveControl := Dialog.FEdits[0];
    Result := Dialog.ShowModal = mrOk;
    if Result then
      for var I := 0 to High(Values) do Values[I] := Dialog.FEdits[I].Text;
  finally Dialog.Free; end;
end;

{ One of several }

type
  TChooseWindow = class(TPromptWindow)
  private
    FAll: TArray<TOption>;
    FList: TOptionList;
    FSearch: TEdit;
    FRows, FPicked: Integer;
    FRemoved: Boolean;
    procedure Filter(Sender: TObject);
    procedure SearchKey(Sender: TObject; var Key: Word; Shift: TShiftState);
  protected
    function Arrange: Integer; override;
    function EnterPressed: Boolean; override;
  end;

function TChooseWindow.Arrange: Integer;
begin
  Result := 14;
  if FSearch <> nil then
  begin
    Place(FSearch, Side, Result, FWide - 2 * Side, 42);
    Inc(Result, 42 + 12);
  end;
  Place(FList, Side, Result, FWide - 2 * Side, FRows * RowPitch - (RowPitch - RowHigh));
  Inc(Result, FRows * RowPitch - (RowPitch - RowHigh) + Side);
end;

procedure TChooseWindow.Filter(Sender: TObject);
begin
  var Words := LowerCase(Trim(FSearch.Text));
  var Found: TArray<TOption> := nil;
  for var Option in FAll do
    if (Words = '') or LowerCase(Option.Text).Contains(Words) then Found := Found + [Option];
  FList.Fill(Found);
  if (Words <> '') and (Found <> nil) then FList.Travel(VK_HOME);
end;

procedure TChooseWindow.SearchKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key in [VK_UP, VK_DOWN, VK_PRIOR, VK_NEXT]) and FList.Travel(Key) then Key := 0;
end;

function TChooseWindow.EnterPressed: Boolean;
begin
  FList.ChooseHot;
  Result := True;
end;

function ChooseOption(const Title: string; const Options: TArray<TOption>; out Removed: Boolean): Integer;
begin
  var Dialog := TChooseWindow.CreatePrompt(Application, Title, 440);
  try
    // As wide as its longest line, within reason.
    var Wide := 0;
    Dialog.Canvas.Font.Name := PlayerUIFont;
    Dialog.Canvas.Font.Size := 10; Dialog.Canvas.Font.Style := [fsBold];
    Wide := Dialog.Canvas.TextWidth(Title);
    Dialog.Canvas.Font.Size := 10; Dialog.Canvas.Font.Style := [];
    for var Option in Options do Wide := Max(Wide, Dialog.Canvas.TextWidth(Option.Text));
    Dialog.FWide := EnsureRange(MulDiv(Wide, 96, Dialog.CurrentPPI) + 2 * Side + 122, 400, 760);
    Dialog.FAll := Options;
    Dialog.FPicked := -1;
    Dialog.FRows := EnsureRange(Length(Options), 1, 8);
    if Length(Options) > 9 then
    begin
      Dialog.FSearch := Dialog.NewEdit('', False);
      Dialog.FSearch.OnChange := Dialog.Filter;
      Dialog.FSearch.OnKeyDown := Dialog.SearchKey;
    end;
    Dialog.FList := TOptionList.Create(Dialog);
    Dialog.FList.Parent := Dialog.FSheet;
    Dialog.FList.Fill(Options);
    var Window := Dialog;
    Dialog.FList.OnChoose := procedure(Index: Integer) begin Window.FPicked := Index; Window.ModalResult := mrOk; end;
    Dialog.FList.OnRemove := procedure(Index: Integer) begin Window.FPicked := Index; Window.FRemoved := True; Window.ModalResult := mrOk; end;
    Dialog.AddTitle;
    Dialog.Dress([]);
    if Dialog.FSearch <> nil then
    begin
      Dialog.ActiveControl := Dialog.FSearch;
      SendMessage(Dialog.FSearch.Handle, $1501 {EM_SETCUEBANNER}, 1, LPARAM(PChar(Translate('Search'))));
    end
    else Dialog.ActiveControl := Dialog.FList;
    Dialog.ShowModal;
    Result := Dialog.FPicked;
    Removed := Dialog.FRemoved;
  finally Dialog.Free; end;
end;

{ What the computer does, and when }

type
  TPowerWindow = class(TPromptWindow)
  private
    FTiles: TArray<TGlyphTile>;
    FSoon: TArray<TPlayerTextButton>;
    FEdit: TEdit;
    FYes: TPlayerTextButton;
    FAction: Integer;
    procedure Pick(Sender: TObject);
    procedure Soon(Sender: TObject);
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  end;

const
  SoonMinutes: array[0..3] of Integer = (15, 30, 60, 120);

procedure TPowerWindow.Pick(Sender: TObject);
begin
  FAction := TControl(Sender).Tag;
  for var Tile in FTiles do Tile.Chosen := Tile.Tag = FAction;
end;

procedure TPowerWindow.Soon(Sender: TObject);
begin
  FEdit.Text := FormatDateTime('hh:nn', IncMinute(Now, TControl(Sender).Tag));
end;

function TPowerWindow.Arrange: Integer;
begin
  var Half := (FWide - 2 * Side - 10) div 2;
  for var I := 0 to High(FTiles) do
    Place(FTiles[I], Side + (I mod 2) * (Half + 10), 14 + (I div 2) * 62, Half, 52);
  Result := 14 + 2 * 62 + 40;
  Place(FEdit, Side, Result, 112, 42);
  var X := Side + 112 + 10;
  var Wide := (FWide - Side - X - 3 * 8) div 4;
  for var I := 0 to High(FSoon) do Place(FSoon[I], X + I * (Wide + 8), Result, Wide, 42);
  Inc(Result, 42 + 44);
  Answers(Result, [FYes]);
  Inc(Result, AnswerHigh + Side);
end;

procedure TPowerWindow.DrawSheet(Canvas: TCanvas);
begin
  inherited;
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  DrawWords(Canvas, Translate('When?'), Spot(Side + 2, 148, FWide - 2 * Side, 22), 10, DP_COLOR_TEXT, Near, True);
  DrawWords(Canvas, Translate('A time such as 23:30, or the minutes from now.'), Spot(Side + 2, 224, FWide - 2 * Side, 20), 8, DP_COLOR_MUTED, Near);
end;

function AskPower(const Title: string; const Actions: TArray<string>; out Action: Integer; out When: string): Boolean;
const
  Signs: array[0..3] of TUiGlyph = (ugWindow, ugClock, ugScreen, ugPlug);
begin
  var Dialog := TPowerWindow.CreatePrompt(Application, Title, 480);
  try
    for var I := 0 to High(Actions) do
    begin
      var Tile := TGlyphTile.Create(Dialog);
      Tile.Parent := Dialog.FSheet;
      Tile.Beside := True;
      Tile.Calm := True;
      Tile.Caption := Actions[I];
      Tile.Glyph := Signs[Min(I, 3)];
      Tile.Tag := I;
      Tile.OnClick := Dialog.Pick;
      Dialog.FTiles := Dialog.FTiles + [Tile];
    end;
    Dialog.FTiles[0].Chosen := True;
    Dialog.FEdit := Dialog.NewEdit(FormatDateTime('hh:nn', IncHour(Now)), True);
    Dialog.FEdit.Alignment := taCenter;
    for var Minutes in SoonMinutes do
    begin
      var Button := Dialog.NewButton('', Dialog.Soon);
      Button.Caption := '+' + IntToStr(Minutes) + ' ' + Translate('min');
      Button.CornerRadius := 10;
      Button.Tag := Minutes;
      Dialog.FSoon := Dialog.FSoon + [Button];
    end;
    Dialog.FYes := Dialog.Answer('Schedule', True, mrOk);
    Dialog.FYes.UseGlyph(ugClock);
    var Wide := 0;
    for var Button in Dialog.FSoon do Wide := Max(Wide, Dialog.ButtonWide(Button, 70));
    Dialog.FWide := Max(480, 2 * Side + 122 + 4 * Wide + 24);
    Dialog.AddTitle;
    Dialog.Dress([]);
    Dialog.ActiveControl := Dialog.FEdit;
    Result := Dialog.ShowModal = mrOk;
    Action := Dialog.FAction;
    When := Dialog.FEdit.Text;
  finally Dialog.Free; end;
end;

end.
