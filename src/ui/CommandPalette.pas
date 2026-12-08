unit CommandPalette;

interface

uses Vcl.Forms, Vcl.Menus;

procedure ShowCommandPalette(Owner: TForm; const Groups: array of TMenuItem);

implementation

uses PlayerChrome,
  Winapi.Windows, Winapi.Messages, System.Classes, System.SysUtils, System.Types, Vcl.Controls,
  Vcl.Graphics, Vcl.StdCtrls, Winapi.GDIPAPI, Winapi.GDIPOBJ,
  CurvedControls, PlayerDialogs, PlayerLanguage;

type
  TCommandResultList = class(TListBox)
  private
    procedure CNDrawItem(var Msg: TWMDrawItem); message CN_DRAWITEM;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  end;

  TCommandPalette = class(TPlayerWindow)
  private
    FSearch: TEdit;
    FResults: TListBox;
    FEmpty: TLabel;
    FPrompt: TLabel;
    FCommands: TStringList;
    FChosen: TMenuItem;
    procedure Filter(Sender: TObject);
    procedure Choose(Sender: TObject);
    procedure HandleKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DrawResult(Control: TWinControl; Index: Integer; Rect: TRect;
      State: TOwnerDrawState);
  public
    constructor CreatePalette(Owner: TForm; const Groups: array of TMenuItem);
    destructor Destroy; override;
  end;

function CommandText(Item: TMenuItem): string;
begin
  Result := Translate(Item.Caption);
  if Result <> Item.Caption then Exit;
  Result := Translate(StringReplace(StringReplace(Item.Caption, '&&', #1, [rfReplaceAll]), '&', '', [rfReplaceAll]).Replace(#1, '&'));
end;

procedure TCommandResultList.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := Params.Style and not WS_VSCROLL;
end;

procedure TCommandResultList.CNDrawItem(var Msg: TWMDrawItem);
begin
  if Msg.DrawItemStruct <> nil then
    Msg.DrawItemStruct^.itemState := Msg.DrawItemStruct^.itemState and not ODS_FOCUS;
  inherited;
end;

constructor TCommandPalette.CreatePalette(Owner: TForm; const Groups: array of TMenuItem);

  procedure Collect(Item: TMenuItem; const Group: string);
  var
    CaptionText: string;
  begin
    if not Item.Enabled or not Item.Visible or (Item.Caption = '-') then Exit;
    if Item.Count > 0 then
    begin
      for var I := 0 to Item.Count - 1 do
        Collect(Item.Items[I], CommandText(Item));
    end
    else if Assigned(Item.OnClick) then
    begin
      CaptionText := CommandText(Item);
      if Group <> '' then CaptionText := CaptionText + '  ·  ' + Group;
      if Item.ShortCut <> 0 then
        CaptionText := CaptionText + '  ·  ' + ShortCutToText(Item.ShortCut);
      FCommands.AddObject(CaptionText, Item);
    end;
  end;

begin
  inherited CreateNew(Owner);
  FCommands := TStringList.Create;
  Caption := 'Quick search';
  Position := poOwnerFormCenter;
  BorderStyle := bsDialog;
  PopupMode := pmExplicit;
  PopupParent := Owner;
  KeyPreview := True;
  OnKeyDown := HandleKey;
  DoubleBuffered := True;
  ClientWidth := 560;
  ClientHeight := 386;
  for var Item in Groups do Collect(Item, '');

  FPrompt := TLabel.Create(Self);
  FPrompt.Parent := Self;
  FPrompt.Caption := 'Search player commands';
  FPrompt.AutoSize := False;
  FPrompt.SetBounds(17, 12, 526, 20);

  FSearch := TEdit.Create(Self);
  FSearch.Parent := Self;
  FSearch.SetBounds(16, 37, 528, 34);
  FSearch.OnChange := Filter;

  var ResultsCard := TModernCardPanel.Create(Self);
  ResultsCard.Parent := Self;
  ResultsCard.SetBounds(16, 82, 528, 288);
  ResultsCard.CardColor := DP_COLOR_SURFACE;
  ResultsCard.BorderColor := DP_COLOR_BORDER;
  ResultsCard.CornerRadius := 12;
  FResults := TCommandResultList.Create(Self);
  FResults.Parent := ResultsCard;
  FResults.SetBounds(8, 8, 512, 272);
  FResults.Style := lbOwnerDrawFixed;
  FResults.BorderStyle := bsNone;
  FResults.IntegralHeight := False;
  FResults.OnDrawItem := DrawResult;
  FResults.OnDblClick := Choose;
  FResults.TabStop := False;

  FEmpty := TLabel.Create(Self);
  FEmpty.Parent := ResultsCard;
  FEmpty.Caption := 'No matching commands';
  FEmpty.SetBounds(12, 14, 500, 24);
  FEmpty.AutoSize := False;
  var SearchIcon := TLabel.Create(Self);
  SearchIcon.Parent := Self;
  SearchIcon.Font.Name := 'Segoe MDL2 Assets';
  SearchIcon.Font.Color := DP_COLOR_ACCENT;
  SearchIcon.Caption := #$E721;
  SearchIcon.Left := 17;
  SearchIcon.Top := 14;
  FPrompt.SetBounds(38, 12, 505, 20);
  if PlayerIsArabic then
  begin
    FSearch.BiDiMode := bdRightToLeft;
    FEmpty.Alignment := taRightJustify;
    FPrompt.Alignment := taRightJustify;
    SearchIcon.Left := 528;
    FPrompt.SetBounds(17, 12, 505, 20);
  end;
  ApplyPlayerAppearance(Self);
  SearchIcon.Font.Color := DP_COLOR_ACCENT;
  FResults.ItemHeight := MulDiv(36, CurrentPPI, 96);
  ActiveControl := FSearch;
  Filter(nil);
end;

destructor TCommandPalette.Destroy;
begin
  FCommands.Free;
  inherited;
end;

procedure TCommandPalette.Filter(Sender: TObject);
var
  Query: string;
begin
  Query := LowerCase(Trim(FSearch.Text));
  FResults.Items.BeginUpdate;
  try
    FResults.Items.Clear;
    for var I := 0 to FCommands.Count - 1 do
      if (Query = '') or LowerCase(FCommands[I]).Contains(Query) then
        FResults.Items.AddObject(FCommands[I], FCommands.Objects[I]);
    if FResults.Items.Count > 0 then FResults.ItemIndex := 0;
  finally
    FResults.Items.EndUpdate;
  end;
  ShowScrollBar(FResults.Handle, SB_VERT, False);
  FResults.Visible := FResults.Items.Count > 0;
  FEmpty.Visible := not FResults.Visible;
end;

procedure TCommandPalette.DrawResult(Control: TWinControl; Index: Integer;
  Rect: TRect; State: TOwnerDrawState);
var
  Flags: Cardinal;
begin
  if Index < 0 then Exit;
  with FResults.Canvas do
  begin
    Brush.Color := DP_COLOR_SURFACE;
    Brush.Style := bsSolid;
    FillRect(Rect);
    if odSelected in State then
    begin
      var R := Rect;
      InflateRect(R, -2, -3);
      var G := TGPGraphics.Create(Handle);
      var Path := TGPGraphicsPath.Create;
      var Fill := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCSOFT));
      try
        G.SetSmoothingMode(SmoothingModeAntiAlias);
        var D := MulDiv(12, CurrentPPI, 96);
        Path.AddArc(R.Left, R.Top, D, D, 180, 90);
        Path.AddArc(R.Right-D, R.Top, D, D, 270, 90);
        Path.AddArc(R.Right-D, R.Bottom-D, D, D, 0, 90);
        Path.AddArc(R.Left, R.Bottom-D, D, D, 90, 90);
        Path.CloseFigure;
        G.FillPath(Fill, Path);
      finally
        Fill.Free;
        Path.Free;
        G.Free;
      end;
    end;
    Font.Color := DP_COLOR_TEXT;
    SetBkMode(Handle, TRANSPARENT);
    InflateRect(Rect, -10, 0);
    Flags := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
    if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
    DrawText(Handle, PChar(FResults.Items[Index]), -1, Rect, Flags);
  end;
end;

procedure TCommandPalette.Choose(Sender: TObject);
begin
  if FResults.ItemIndex < 0 then Exit;
  FChosen := TMenuItem(FResults.Items.Objects[FResults.ItemIndex]);
  ModalResult := mrOk;
end;

procedure TCommandPalette.HandleKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_ESCAPE: ModalResult := mrCancel;
    VK_RETURN: Choose(Sender);
    VK_UP, VK_DOWN:
      if FResults.Items.Count > 0 then
      begin
        var Index := FResults.ItemIndex;
        if Key = VK_UP then Dec(Index) else Inc(Index);
        if (Index >= 0) and (Index < FResults.Items.Count) then
          FResults.ItemIndex := Index;
      end;
  else
    Exit;
  end;
  Key := 0;
end;

procedure ShowCommandPalette(Owner: TForm; const Groups: array of TMenuItem);
var
  Palette: TCommandPalette;
  Chosen: TMenuItem;
begin
  Chosen := nil;
  Palette := TCommandPalette.CreatePalette(Owner, Groups);
  try
    if Palette.ShowModal = mrOk then Chosen := Palette.FChosen;
  finally
    Palette.Free;
  end;
  if Assigned(Chosen) then Chosen.Click;
end;

end.
