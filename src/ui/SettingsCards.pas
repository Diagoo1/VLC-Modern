unit SettingsCards;

// A page of settings as one column of cards: an icon and a title, the lists
// in even columns with their names above, the switches in pairs below. The
// places are worked out here, for every page, language and width.

interface

uses Winapi.Windows, Vcl.Controls, Vcl.StdCtrls, IconSets, CurvedControls;

// Turns a group box into a card. Own = its content keeps its own layout.
procedure MakeCard(Group: TGroupBox; Glyph: TUiGlyph; Own: Boolean = False);
// Its height is what the other cards of the page leave, between these two (design units).
procedure FillCard(Group: TGroupBox; Least, Most: Integer);
// Narrowest: the least width the page can have in this window; what fits side by
// side is decided for it, so nothing changes its row when the page grows.
// Inset: what the frames around the page already take from its edges.
procedure ArrangeCards(Page: TWinControl; RTL: Boolean; Narrowest: Integer; Inset: Integer = 0);
// Two of these after each other stand side by side, as tall as each other.
procedure PairCard(Group: TGroupBox);
// A drawing in the card: over its lists, or beside them at the far end. Its
// height is at least Least and takes what the page leaves up to Most.
procedure ShowInCard(Group: TGroupBox; Part: TWinControl; Beside: Boolean; Least, Most: Integer);
// A switch that stands in the first line of the card, at its end.
procedure CornerInCard(Group: TGroupBox; Switch: TPlayerCheckBox);
procedure PaintCard(DC: HDC; Group: TGroupBox; W: Integer = 0; H: Integer = 0);

const CardHead = 44; // where the content of a card starts

implementation

uses System.Classes, System.Types, System.SysUtils, System.Math, System.Generics.Collections, System.Generics.Defaults,
  Vcl.Graphics, Winapi.GDIPAPI, Winapi.GDIPOBJ, ComboMenus, PlayerLanguage, PremiumParts;

type
  TCellKind = (ckNote, ckSlider, ckField, ckSwitch);
  TCell = record
    Kind: TCellKind;
    Control, Caption: TControl;
    Wide: Boolean;
  end;
  // Lives with its group: what belongs together, read once from the design.
  TCardPlan = class(TComponent)
  public
    Glyph: TUiGlyph;
    Own, Learned: Boolean;
    Half, Beside: Boolean;
    Picture: TWinControl;
    Corner: TPlayerCheckBox;
    Order, Least, Most: Integer;
    Cells: TArray<TCell>;
    procedure Learn(Group: TGroupBox);
  end;

function PlanOf(Group: TControl): TCardPlan;
begin
  Result := nil;
  if CardParent(Group) then Result := Group.FindComponent('CardPlan') as TCardPlan;
end;

procedure MakeCard(Group: TGroupBox; Glyph: TUiGlyph; Own: Boolean);
begin
  if Group.FindComponent('CardPlan') <> nil then Exit;
  var Plan := TCardPlan.Create(Group);
  Plan.Name := 'CardPlan';
  Plan.Glyph := Glyph;
  Plan.Own := Own;
  Plan.Order := Group.Top;
  Group.HelpKeyword := 'card';
end;

procedure FillCard(Group: TGroupBox; Least, Most: Integer);
begin
  PlanOf(Group).Least := Least;
  PlanOf(Group).Most := Most;
end;

procedure PairCard(Group: TGroupBox);
begin PlanOf(Group).Half := True; end;

procedure ShowInCard(Group: TGroupBox; Part: TWinControl; Beside: Boolean; Least, Most: Integer);
begin
  var Plan := PlanOf(Group);
  Part.Parent := Group;
  Plan.Picture := Part;
  Plan.Beside := Beside;
  Plan.Least := Least;
  Plan.Most := Most;
end;

procedure CornerInCard(Group: TGroupBox; Switch: TPlayerCheckBox);
begin
  Switch.Parent := Group;
  PlanOf(Group).Corner := Switch;
end;

procedure TCardPlan.Learn(Group: TGroupBox);
begin
  if Learned then Exit;
  Learned := True;
  var Items := TList<TControl>.Create;
  try
    for var I := 0 to Group.ControlCount - 1 do
      if Group.Controls[I].Visible and (Group.Controls[I] <> Picture) and (Group.Controls[I] <> Corner) then Items.Add(Group.Controls[I]);
    // Reading order of the design, whole rows first.
    Items.Sort(TComparer<TControl>.Construct(
      function(const A, B: TControl): Integer
      begin
        Result := A.Top - B.Top;
        if Abs(Result) < 8 then Result := A.Left - B.Left;
      end));
    for var Item in Items do
    begin
      var Cell := Default(TCell);
      Cell.Control := Item;
      if Item is TLabel then Continue
      else if Item is TPlayerCheckBox then Cell.Kind := ckSwitch
      else if Item is TPlayerSlider then Cell.Kind := ckSlider
      else Cell.Kind := ckField;
      if Item is TPlayerDropList then TPlayerDropList(Item).OnCard := True;
      var Best := MaxInt;
      if Cell.Kind in [ckSlider, ckField] then
        for var Other in Items do
          if (Other is TLabel) then
          begin
            var Away := Item.Top - Other.Top;
            var Fits := (Away > 0) and (Away < MulDiv(44, Group.CurrentPPI, 96)) and
              (Abs(Item.Left - Other.Left) < MulDiv(30, Group.CurrentPPI, 96));
            if Cell.Kind = ckSlider then Fits := Abs(Away) < MulDiv(30, Group.CurrentPPI, 96);
            if (Item is TPlayerTextButton) then Fits := False;
            if Fits and (Abs(Away) < Best) then begin Best := Abs(Away); Cell.Caption := Other; end;
          end;
      Cells := Cells + [Cell];
    end;
    for var Item in Items do
      if Item is TLabel then
      begin
        var Taken := False;
        for var Cell in Cells do Taken := Taken or (Cell.Caption = Item);
        if Taken then Continue;
        var Note := Default(TCell);
        Note.Control := Item;
        Cells := [Note] + Cells;
      end;
  finally Items.Free; end;
end;

procedure ArrangeCards(Page: TWinControl; RTL: Boolean; Narrowest: Integer; Inset: Integer);
var Tight: Single;

  function S(const Value: Single): Integer;
  begin Result := Round(Value * Page.CurrentPPI / 96); end;

  // Air gives way when the window is low; the fields themselves do not.
  function A(const Value: Single): Integer;
  begin Result := Round(Value * Tight * Page.CurrentPPI / 96); end;

  procedure Put(Control: TControl; X, Y, W, H: Integer);
  begin
    if RTL then X := Control.Parent.ClientWidth - X - W;
    if (Control.Left <> X) or (Control.Top <> Y) or (Control.Width <> W) or (Control.Height <> H) then
      Control.SetBounds(X, Y, W, H);
  end;

  // The height the card needs; with a height given, everything is put into it.
  function Fill(Group: TGroupBox; Plan: TCardPlan; Wide, Full: Integer): Integer;

    function Flow(Start, Room: Integer; Place, Column1: Boolean; Loose: Integer; out Rows: Integer): Integer;
    begin
    var Edge := S(18);
    var Gap := S(20);
    Rows := 0;
    Result := Start;
    var Fields := 0;
    for var Cell in Plan.Cells do if Cell.Kind = ckField then Inc(Fields);
    var Columns := 2;
    if (Fields > 0) and (Fields mod 3 = 0) then Columns := 3;
    if Column1 then Columns := 1;
    // Switches come first in a card without lists: a button under them acts on them.
    var Named := False;
    for var Cell in Plan.Cells do Named := Named or ((Cell.Kind = ckField) and (Cell.Caption <> nil));
    var Sequence: TArray<TCellKind> := [ckNote, ckSlider, ckField, ckSwitch];
    if not Named then Sequence := [ckNote, ckSlider, ckSwitch, ckField];
    for var Kind in Sequence do
    begin
      var Column := 0;
      var Count := Columns;
      if Kind = ckSwitch then Count := 2;
      if Column1 or (Kind in [ckNote, ckSlider]) then Count := 1;
      var Cellwide := (Room - Gap * (Count - 1)) div Count;
      var Row := A(30);
      if Kind = ckField then Row := S(32) + A(12) + S(23) * Ord(Named);
      if Kind = ckSlider then Row := S(28) + A(8);
      Inc(Row, Loose);
      var Any := False;
      // Long sentences go last, so the short ones stay in pairs.
      var Line: TArray<TCell> := Plan.Cells;
      if (Kind = ckSwitch) and not Column1 then
      begin
        Line := nil;
        var Pair := (Min(Room, Narrowest - S(18) - 2 * S(20) - 2 * Edge) - Gap) div 2;
        var Lone: TControl := nil;
        for var Cell in Plan.Cells do
          if (Cell.Kind = ckSwitch) and (SwitchWidth(TPlayerCheckBox(Cell.Control)) <= Pair) then
            if Lone = nil then Lone := Cell.Control else Lone := nil;
        // One without a partner takes the whole row too: the switches line up.
        if Lone <> nil then
          for var Cell in Plan.Cells do
            if (Cell.Kind = ckSwitch) and (SwitchWidth(TPlayerCheckBox(Cell.Control)) <= Pair) then Lone := Cell.Control;
        for var Long := False to True do
          for var Cell in Plan.Cells do
            if (Cell.Kind = ckSwitch) and
              (((SwitchWidth(TPlayerCheckBox(Cell.Control)) > Pair) or (Cell.Control = Lone)) = Long) then
            begin
              Line := Line + [Cell];
              Line[High(Line)].Wide := Long;
            end;
      end;
      for var Cell in Line do
      begin
        if (Cell.Kind <> Kind) or not Cell.Control.Visible then Continue;
        Any := True;
        var W := Cellwide;
        // Alone in its row, a button needs no room for a name above it.
        var Bare := Column1 and Named and (Kind = ckField) and (Cell.Caption = nil);
        if Cell.Wide then
        begin
          // A long sentence has a row for itself.
          if Column > 0 then begin Inc(Result, Row); Column := 0; end;
          W := Room;
        end;
        var X := Edge + Column * (Cellwide + Gap);
        if Place then
          case Kind of
            ckNote:
              begin
                TLabel(Cell.Control).AutoSize := False;
                if RTL then TLabel(Cell.Control).Alignment := taRightJustify;
                Put(Cell.Control, X, Result, W, S(20));
              end;
            ckSlider:
              begin
                Put(Cell.Control, X - S(6), Result, W - S(52), S(28));
                if Cell.Caption <> nil then
                begin
                  TLabel(Cell.Caption).AutoSize := False;
                  TLabel(Cell.Caption).Layout := tlCenter;
                  TLabel(Cell.Caption).Alignment := taRightJustify;
                  if RTL then TLabel(Cell.Caption).Alignment := taLeftJustify;
                  Put(Cell.Caption, X + W - S(52), Result, S(52), S(28));
                end;
              end;
            ckField:
              begin
                var Y := Result;
                if Named and not Bare then Inc(Y, S(23));
                if Cell.Caption <> nil then
                begin
                  TLabel(Cell.Caption).AutoSize := False;
                  TLabel(Cell.Caption).Layout := tlTop;
                  TLabel(Cell.Caption).EllipsisPosition := epEndEllipsis;
                  // A name above its list needs no colon.
                  if string(TLabel(Cell.Caption).Caption).EndsWith(':') then
                    TLabel(Cell.Caption).Caption := string(TLabel(Cell.Caption).Caption).TrimRight([':', ' ']);
                  Put(Cell.Caption, X, Result, W, S(20));
                end;
                Put(Cell.Control, X, Y, W, S(32));
              end;
            ckSwitch: Put(Cell.Control, X, Result, W, Row - S(2) - Loose);
          end;
        Inc(Column);
        if (Column = Count) or (W > Cellwide) then begin Inc(Result, Row); Inc(Rows); Column := 0; end;
        if Bare then Dec(Result, S(23));
      end;
      if Any and (Column > 0) then begin Inc(Result, Row); Inc(Rows); end;
    end;
    if Sequence[3] = ckSwitch then Inc(Result, A(8)) else Inc(Result, A(4));
    end;

  begin
    if (Plan.Picture = nil) and (Plan.Most > 0) then Exit(S(Plan.Least));
    if Plan.Own then Exit(Group.Height);
    Plan.Learn(Group);
    var Room := Wide - 2 * S(18);
    var Start := A(CardHead);
    if Plan.Beside then Room := (Room - S(20)) div 2
    else if Plan.Picture <> nil then Inc(Start, S(Plan.Least) + S(12));
    var Rows: Integer;
    var Narrow := Plan.Half or Plan.Beside;
    var Ends := Flow(Start, Room, False, Narrow, 0, Rows);
    Result := Ends;
    if Plan.Beside then Result := Max(Result, A(CardHead) + S(Plan.Least) + S(16));
    if Full = 0 then Exit;
    var Loose := 0;
    if Plan.Picture <> nil then
      if Plan.Beside then Put(Plan.Picture, Wide - S(16) - Room, A(CardHead), Room, Full - A(CardHead) - S(16))
      else
      begin
        Put(Plan.Picture, S(16), A(CardHead), Wide - 2 * S(16), S(Plan.Least) + Full - Ends);
        Inc(Start, Full - Ends);
      end;
    if Plan.Corner <> nil then
    begin
      var Long := SwitchWidth(Plan.Corner);
      Put(Plan.Corner, Wide - S(16) - Long, S(10), Long, S(24));
    end;
    // What is left over goes between the rows, not under the last one.
    if (Plan.Beside or Plan.Half) and (Rows > 0) then Loose := EnsureRange((Full - Ends) div Rows, 0, S(26));
    Flow(Start, Room, True, Narrow, Loose, Rows);
  end;

  function LineHeight(const Line: TArray<TGroupBox>; Wide: Integer): Integer;
  begin
    if Length(Line) = 2 then Wide := (Wide - S(12)) div 2;
    Result := 0;
    for var Group in Line do Result := Max(Result, Fill(Group, PlanOf(Group), Wide, 0));
  end;

begin
  var Groups := TList<TGroupBox>.Create;
  try
    for var I := 0 to Page.ControlCount - 1 do
      if (Page.Controls[I] is TGroupBox) and (PlanOf(Page.Controls[I]) <> nil) then Groups.Add(TGroupBox(Page.Controls[I]));
    if Groups.Count = 0 then Exit;
    Groups.Sort(TComparer<TGroupBox>.Construct(
      function(const A, B: TGroupBox): Integer begin Result := PlanOf(A).Order - PlanOf(B).Order; end));
    var Lines: TArray<TArray<TGroupBox>> := nil;
    for var Group in Groups do
      if PlanOf(Group).Half and (Lines <> nil) and (Length(Lines[High(Lines)]) = 1) and PlanOf(Lines[High(Lines)][0]).Half then
        Lines[High(Lines)] := Lines[High(Lines)] + [Group]
      else Lines := Lines + [[Group]];
    var Edge := MulDiv(20, Page.CurrentPPI, 96) - Inset;
    var Wide := Max(MulDiv(420, Page.CurrentPPI, 96), Page.ClientWidth - 2 * Edge);
    var Tall := Page.ClientHeight + Inset;
    Tight := 1;
    var Total := 0;
    for var Line in Lines do Inc(Total, LineHeight(Line, Wide) + S(12));
    // Closing in step by step: only the air shrinks, so the gain is measured.
    while (Total > Tall + S(4)) and (Tight > 0.72) do
    begin
      Tight := Tight - 0.02;
      Total := 0;
      for var Line in Lines do Inc(Total, LineHeight(Line, Wide) + A(12));
    end;
    var Spare := Tall + S(4) - Total;
    var Y := MulDiv(2, Page.CurrentPPI, 96) - Inset;
    for var Line in Lines do
    begin
      var High_ := LineHeight(Line, Wide);
      var Grow := 0;
      for var Group in Line do Grow := Max(Grow, PlanOf(Group).Most - PlanOf(Group).Least);
      if Grow > 0 then
      begin
        var More := EnsureRange(Spare, 0, S(Grow));
        Inc(High_, More);
        Dec(Spare, More);
      end;
      var Each := Wide;
      if Length(Line) = 2 then Each := (Wide - S(12)) div 2;
      for var I := 0 to High(Line) do
      begin
        var X := Edge;
        if I = 1 then X := Edge + Wide - Each;
        Put(Line[I], X, Y, Each, High_);
        Fill(Line[I], PlanOf(Line[I]), Each, High_);
      end;
      Inc(Y, High_ + A(12));
    end;
  finally Groups.Free; end;
end;

procedure PaintCard(DC: HDC; Group: TGroupBox; W, H: Integer);
begin
  var Plan := PlanOf(Group);
  var U: Single := Group.CurrentPPI / 96;
  if W = 0 then begin W := Group.ClientWidth; H := Group.ClientHeight; end;
  var RTL := Group.BiDiMode <> bdLeftToRight;
  // The first line follows the air of the content below it.
  var Middle: Single := 22 * U;
  if Plan = nil then Exit;
  if not Plan.Own then
    for var Cell in Plan.Cells do
      if Cell.Control.Visible then
      begin
        var First := Cell.Control.Top;
        if Cell.Caption <> nil then First := Min(First, Cell.Caption.Top);
        Middle := Min(Middle, First / 2 + U);
      end;
  if Plan.Picture <> nil then Middle := Min(Middle, Plan.Picture.Top / 2 + U);
  var G := TGPGraphics.Create(DC);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    var Path := TGPGraphicsPath.Create;
    var Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ELEVATED));
    var Pen := TGPPen.Create(CardLine, 1);
    try
      var D: Single := 24 * U;
      Path.AddArc(0.5, 0.5, D, D, 180, 90);
      Path.AddArc(W - 0.5 - D, 0.5, D, D, 270, 90);
      Path.AddArc(W - 0.5 - D, H - 0.5 - D, D, D, 0, 90);
      Path.AddArc(0.5, H - 0.5 - D, D, D, 90, 90);
      Path.CloseFigure;
      G.FillPath(Brush, Path);
      if CardLine <> 0 then G.DrawPath(Pen, Path);
    finally Pen.Free; Brush.Free; Path.Free; end;
    var X: Single := 28 * U;
    if RTL then X := W - X;
    if Trim(Group.Caption) <> '' then DrawUiGlyph(G, Plan.Glyph, X, Middle, 20 * U, MakeGDIColor(DP_COLOR_ACCENT));
  finally G.Free; end;
  var Canvas := TCanvas.Create;
  try
    Canvas.Handle := DC;
    Canvas.Font.Assign(Group.Font);
    Canvas.Font.Name := PlayerUIFont;
    Canvas.Font.Size := 10;
    Canvas.Font.Style := [fsBold];
    Canvas.Font.Color := DP_COLOR_TEXT;
    Canvas.Brush.Style := bsClear;
    var Far := Round(16 * U);
    if Plan.Corner <> nil then Inc(Far, Plan.Corner.Width);
    var Words := Rect(Round(46 * U), Round(Middle - 14 * U), W - Far, Round(Middle + 14 * U));
    var Flags: Cardinal := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
    if RTL then
    begin
      Words := Rect(Far, Words.Top, W - Round(46 * U), Words.Bottom);
      Flags := Flags or DT_RIGHT or DT_RTLREADING;
    end;
    DrawText(Canvas.Handle, PChar(Trim(Group.Caption)), -1, Words, Flags);
    Canvas.Handle := 0;
  finally Canvas.Free; end;
end;

end.
