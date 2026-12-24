unit ComboMenus;
interface
uses System.Classes, Winapi.Messages, Vcl.Controls, Vcl.ExtCtrls, Vcl.Menus, Vcl.StdCtrls;

type
  TPlayerDropList = class(TCustomControl)
  private
    FOnCard: Boolean;
    FItems: TStringList;
    FItemIndex: Integer;
    FMenu: TMenuItem;
    FArrowTimer: TTimer;
    FArrowAngle: Single;
    FAllowCustomInput: Boolean;
    FEditor: TEdit;
    FOnChange: TNotifyEvent;
    function GetEditable: Boolean;
    procedure SetEditable(Value: Boolean);
    procedure EditorKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure EditorFocusChanged(Sender: TObject);
    function GetText: string;
    procedure SetText(const Value: string);
    procedure Choose(Index: Integer);
    procedure AnimateArrow(Sender: TObject);
    procedure SetItems(Value: TStrings);
    function GetItems: TStrings;
    procedure SetItemIndex(Value: Integer);
    procedure ItemsChanged(Sender: TObject);
    procedure SelectItem(Sender: TObject);
    procedure MenuClosed(Sender: TObject);
    procedure OpenList;
    procedure DialogCode(var Message: TMessage); message WM_GETDLGCODE;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure Click; override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    // Stands on a raised card: the field is the darker of the two.
    property OnCard: Boolean read FOnCard write FOnCard;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    property Text: string read GetText write SetText;
  published
    property Editable: Boolean read GetEditable write SetEditable default False;
    property AllowCustomInput: Boolean read FAllowCustomInput write FAllowCustomInput default False;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
    property Items: TStrings read GetItems write SetItems;
    property ItemIndex: Integer read FItemIndex write SetItemIndex default -1;
    property Anchors;
    property Enabled;
    property Font;
    property ParentFont;
    property TabOrder;
    property TabStop default True;
    property Visible;
    property BiDiMode;
    property ParentBiDiMode;
  end;

function ShowComboMenu(Combo: TComboBox): Boolean;
function ComboMenuOpen(Combo: TComboBox): Boolean;
function ComboArrowProgress(Combo: TComboBox): Single;
procedure ConfigureComboMenu(Combo: TComboBox; AllowCustom: Boolean);
implementation
uses System.SysUtils, System.Types, Winapi.Windows, Vcl.Graphics,
  Vcl.Forms, Winapi.GDIPAPI, Winapi.GDIPOBJ, PlayerMenu, PlayerDialogs, CurvedControls, PlayerLanguage;
type
  TComboMenuBinding = class(TComponent)
  private
    Combo: TComboBox;
    Root: TMenuItem;
    Timer: TTimer;
    Progress, Target: Single;
    AllowCustomInput: Boolean;
    procedure Animate(Sender: TObject);
    procedure Closed(Sender: TObject);
    procedure SelectItem(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Open;
  end;
constructor TComboMenuBinding.Create(AOwner: TComponent);
begin
  inherited;
  Name := 'PlayerComboMenu';
  Combo := TComboBox(AOwner);
  Root := TMenuItem.Create(Self);
  Timer:=TTimer.Create(Self); Timer.Enabled:=False; Timer.Interval:=16; Timer.OnTimer:=Animate;
end;
destructor TComboMenuBinding.Destroy;
begin
  if PlayerMenuShows(Root) then ClosePlayerMenus;
  inherited;
end;
procedure TComboMenuBinding.SelectItem(Sender: TObject);
begin
  var Index:=TMenuItem(Sender).Tag;
  if Index<0 then
  begin
    var Value:string:=Combo.Text;
    if not PlayerInput('Enter value','Value:',Value, Combo.BiDiMode = bdLeftToRight) or (Value='') then Exit;
    Index:=Combo.Items.IndexOf(Value);
    if Index<0 then Index:=Combo.Items.Add(Value);
  end;
  Combo.ItemIndex := Index;
  SendMessage(Combo.Handle,CN_COMMAND,MakeWParam(0,CBN_SELCHANGE),Combo.Handle);
end;
procedure TComboMenuBinding.Open;
var OwnerWindow: TWinControl;
begin
  if PlayerMenuShows(Root) then begin ClosePlayerMenus; Exit; end;
  if Assigned(Combo.OnDropDown) then Combo.OnDropDown(Combo);
  Root.Clear;
  for var I:=0 to Combo.Items.Count-1 do
  begin
    var Item:=TMenuItem.Create(Self);
    Item.Caption:=StringReplace(Combo.Items[I],'&','&&',[rfReplaceAll]);
    Item.Tag:=I;
    Item.RadioItem:=True;
    Item.Checked:=I=Combo.ItemIndex;
    Item.OnClick:=SelectItem;
    Root.Add(Item);
  end;
  if AllowCustomInput then
  begin
    var Item:=TMenuItem.Create(Self); Item.Caption:='Enter a custom value...'; Item.Tag:=-1; Item.OnClick:=SelectItem; Root.Add(Item);
  end;
  Root.Tag:=NativeInt(Combo.Handle);
  Target:=1; Timer.Enabled:=True;
  OwnerWindow:=FindControl(GetAncestor(Combo.Handle,GA_ROOT));
  if (Root.Count>0) and (OwnerWindow is TForm) then
    ShowPlayerMenu(TForm(OwnerWindow),Root,Combo.ClientToScreen(Point(0,Combo.Height+4)),Combo.Width,Closed);
end;
procedure TComboMenuBinding.Animate(Sender: TObject);
begin
  Progress:=Progress+(Target-Progress)*0.32;
  if Abs(Target-Progress)<0.01 then begin Progress:=Target; Timer.Enabled:=False; end;
  Combo.Invalidate;
end;
procedure TComboMenuBinding.Closed(Sender: TObject);
begin
  if csDestroying in ComponentState then Exit;
  Target:=0; Timer.Enabled:=True; Combo.Invalidate;
end;
procedure ConfigureComboMenu(Combo: TComboBox; AllowCustom: Boolean);
var Binding:TComboMenuBinding;
begin
  Binding:=TComboMenuBinding(Combo.FindComponent('PlayerComboMenu'));
  if Binding=nil then Binding:=TComboMenuBinding.Create(Combo);
  Binding.AllowCustomInput:=AllowCustom;
end;
function ComboArrowProgress(Combo: TComboBox): Single;
var Binding:TComboMenuBinding;
begin
  Binding:=TComboMenuBinding(Combo.FindComponent('PlayerComboMenu'));
  if Binding=nil then Exit(0);
  Result:=Binding.Progress;
end;
function ComboMenuOpen(Combo: TComboBox): Boolean;
var Binding: TComboMenuBinding;
begin
  Binding:=TComboMenuBinding(Combo.FindComponent('PlayerComboMenu'));
  Result:=(Binding<>nil) and PlayerMenuShows(Binding.Root);
end;
function ShowComboMenu(Combo: TComboBox): Boolean;
var Binding: TComboMenuBinding;
begin
  Result:=Combo.Enabled;
  if not Result then Exit;
  Binding:=TComboMenuBinding(Combo.FindComponent('PlayerComboMenu'));
  if Binding=nil then Binding:=TComboMenuBinding.Create(Combo);
  Binding.Open;
end;
constructor TPlayerDropList.Create(AOwner: TComponent);
begin
  inherited;
  FItems := TStringList.Create;
  FItems.OnChange := ItemsChanged;
  FItemIndex := -1;
  TabStop := True;
  DoubleBuffered := True;
  ControlStyle := ControlStyle + [csOpaque];
end;

destructor TPlayerDropList.Destroy;
begin
  if Assigned(FMenu) and PlayerMenuShows(FMenu) then ClosePlayerMenus;
  FArrowTimer.Free;
  FItems.Free;
  inherited;
end;

function TPlayerDropList.GetItems: TStrings;
begin
  Result := FItems;
end;

procedure TPlayerDropList.SetItems(Value: TStrings);
begin
  FItems.Assign(Value);
end;

procedure TPlayerDropList.ItemsChanged(Sender: TObject);
begin
  if not (csLoading in ComponentState) and (FItemIndex >= FItems.Count) then
    FItemIndex := -1;
  Invalidate;
end;

procedure TPlayerDropList.SetItemIndex(Value: Integer);
begin
  if not (csLoading in ComponentState) and ((Value < -1) or (Value >= FItems.Count)) then
    Value := -1;
  if FItemIndex = Value then Exit;
  FItemIndex := Value;
  Invalidate;
end;

procedure TPlayerDropList.SelectItem(Sender: TObject);
begin
  var Index := TMenuItem(Sender).Tag;
  if Index < 0 then
  begin
    var Value := Text;
    if not PlayerInput('Enter value', 'Value:', Value, True) then Exit;
    Value := Trim(Value);
    if Value = '' then Exit;
    Index := FItems.IndexOf(Value);
    if Index < 0 then Index := FItems.Add(Value);
  end;
  Choose(Index);
end;

function TPlayerDropList.GetText: string;
begin
  if FEditor <> nil then Result := FEditor.Text
  else if (FItemIndex >= 0) and (FItemIndex < FItems.Count) then Result := FItems[FItemIndex]
  else Result := '';
end;

procedure TPlayerDropList.SetText(const Value: string);
begin
  if FEditor <> nil then
  begin
    FEditor.Text := Value;
    Exit;
  end;
  var Index := FItems.IndexOf(Value);
  if (Index < 0) and (Value <> '') and FAllowCustomInput then
    Index := FItems.Add(Value);
  ItemIndex := Index;
end;

procedure TPlayerDropList.Choose(Index: Integer);
begin
  if (FEditor <> nil) and (Index >= 0) and (Index < FItems.Count) then
    FEditor.Text := FItems[Index];
  if Index = ItemIndex then Exit;
  ItemIndex := Index;
  if Assigned(FOnChange) then FOnChange(Self);
end;

function TPlayerDropList.GetEditable: Boolean;
begin
  Result := FEditor <> nil;
end;

procedure TPlayerDropList.SetEditable(Value: Boolean);
begin
  if Value = GetEditable then Exit;
  if not Value then
  begin
    FreeAndNil(FEditor);
    TabStop := True;
    Invalidate;
    Exit;
  end;
  FEditor := TEdit.Create(Self);
  FEditor.BorderStyle := bsNone;
  FEditor.Parent := Self;
  FEditor.StyleElements := [];
  FEditor.Color := DP_COLOR_ELEVATED;
  FEditor.Font.Color := DP_COLOR_TEXT;
  FEditor.ParentBiDiMode := False;
  FEditor.BiDiMode := bdLeftToRight;
  FEditor.OnKeyDown := EditorKeyDown;
  FEditor.OnEnter := EditorFocusChanged;
  FEditor.OnExit := EditorFocusChanged;
  TabStop := False;
  Resize;
end;

procedure TPlayerDropList.EditorKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_F4) or ((Key = VK_DOWN) and (ssAlt in Shift)) then
  begin
    OpenList;
    Key := 0;
  end;
end;

procedure TPlayerDropList.EditorFocusChanged(Sender: TObject);
begin
  Invalidate;
end;

procedure TPlayerDropList.Resize;
begin
  inherited;
  if FEditor = nil then Exit;
  var Pad := MulDiv(10, CurrentPPI, 96);
  var EditorHeight := Abs(FEditor.Font.Height) + MulDiv(6, CurrentPPI, 96);
  var EditorWidth := ClientWidth - Pad - MulDiv(26, CurrentPPI, 96);
  if EditorWidth < 1 then EditorWidth := 1;
  FEditor.SetBounds(Pad, (ClientHeight - EditorHeight) div 2, EditorWidth, EditorHeight);
end;

procedure TPlayerDropList.AnimateArrow(Sender: TObject);
begin
  var Target: Single := 0;
  if Assigned(FMenu) and PlayerMenuShows(FMenu) then Target := 180;
  FArrowAngle := FArrowAngle + (Target - FArrowAngle) * 0.35;
  if Abs(Target - FArrowAngle) < 1 then
  begin
    FArrowAngle := Target;
    FArrowTimer.Enabled := False;
  end;
  Invalidate;
end;

procedure TPlayerDropList.MenuClosed(Sender: TObject);
begin
  if not (csDestroying in ComponentState) and Assigned(FArrowTimer) then FArrowTimer.Enabled := True;
end;

procedure TPlayerDropList.OpenList;
begin
  if not Enabled or (FItems.Count = 0) then Exit;
  if Assigned(FMenu) and PlayerMenuShows(FMenu) then
  begin
    ClosePlayerMenus;
    Exit;
  end;
  var OwnerForm := GetParentForm(Self);
  if not (OwnerForm is TForm) then Exit;
  if FMenu = nil then FMenu := TMenuItem.Create(Self);
  FMenu.Clear;
  for var I := 0 to FItems.Count - 1 do
  begin
    var Item := TMenuItem.Create(FMenu);
    var Caption := FItems[I];
    if FEditor = nil then Caption := Translate(Caption);
    Item.Caption := StringReplace(Caption, '&', '&&', [rfReplaceAll]);
    Item.Tag := I;
    Item.RadioItem := True;
    Item.Checked := (FEditor = nil) and (I = FItemIndex) or
      ((FEditor <> nil) and (FItems[I] = FEditor.Text));
    Item.OnClick := SelectItem;
    FMenu.Add(Item);
  end;
  if FAllowCustomInput then
  begin
    var Item := TMenuItem.Create(FMenu);
    Item.Caption := Translate('Enter a custom value...');
    Item.Tag := -1;
    Item.OnClick := SelectItem;
    FMenu.Add(Item);
  end;
  if FArrowTimer = nil then
  begin
    FArrowTimer := TTimer.Create(Self);
    FArrowTimer.Enabled := False;
    FArrowTimer.Interval := 16;
    FArrowTimer.OnTimer := AnimateArrow;
  end;
  FMenu.Tag := NativeInt(Handle);
  ShowPlayerMenu(TForm(OwnerForm), FMenu, ClientToScreen(Point(0, Height + 4)), Width, MenuClosed);
  FArrowTimer.Enabled := True;
  Invalidate;
end;

procedure TPlayerDropList.Click;
begin
  inherited;
  if (FEditor <> nil) and FEditor.CanFocus then FEditor.SetFocus
  else if CanFocus then SetFocus;
  OpenList;
end;

procedure TPlayerDropList.DialogCode(var Message: TMessage);
begin
  inherited;
  Message.Result := Message.Result or DLGC_WANTARROWS or DLGC_WANTCHARS or DLGC_BUTTON;
  if (Message.LParam <> 0) and (PMsg(Message.LParam)^.wParam = VK_RETURN) then
    Message.Result := Message.Result or DLGC_WANTMESSAGE;
end;

procedure TPlayerDropList.KeyDown(var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_F4, VK_SPACE, VK_RETURN: OpenList;
    VK_UP, VK_DOWN:
      if ssAlt in Shift then OpenList
      else if FItems.Count > 0 then
      begin
        if Key = VK_UP then
        begin
          if FItemIndex > 0 then Choose(FItemIndex - 1);
        end
        else if FItemIndex < FItems.Count - 1 then Choose(FItemIndex + 1);
      end;
    VK_HOME: if FItems.Count > 0 then Choose(0);
    VK_END: if FItems.Count > 0 then Choose(FItems.Count - 1);
  else
    begin
      inherited;
      Exit;
    end;
  end;
  Key := 0;
end;

procedure TPlayerDropList.DoEnter;
begin
  inherited;
  Invalidate;
end;

procedure TPlayerDropList.DoExit;
begin
  inherited;
  Invalidate;
end;

procedure TPlayerDropList.Paint;
begin
  var R := ClientRect;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  if FOnCard then
  begin
    Canvas.Brush.Color := DP_COLOR_ELEVATED;
    if FEditor <> nil then FEditor.Color := DP_COLOR_SURFACE;
  end;
  Canvas.FillRect(R);
  if (Width < 4) or (Height < 4) then Exit;
  var G := TGPGraphics.Create(Canvas.Handle);
  var Path := TGPGraphicsPath.Create;
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    var Diameter := MulDiv(10, CurrentPPI, 96);
    if Diameter > Height - 2 then Diameter := Height - 2;
    if Diameter > Width - 2 then Diameter := Width - 2;
    var RightEdge := Width - 1;
    var BottomEdge := Height - 1;
    Path.AddArc(1, 1, Diameter, Diameter, 180, 90);
    Path.AddArc(RightEdge-Diameter, 1, Diameter, Diameter, 270, 90);
    Path.AddArc(RightEdge-Diameter, BottomEdge-Diameter, Diameter, Diameter, 0, 90);
    Path.AddArc(1, BottomEdge-Diameter, Diameter, Diameter, 90, 90);
    Path.CloseFigure;
    var FillColor := DP_COLOR_ELEVATED;
    if FOnCard then FillColor := DP_COLOR_SURFACE;
    var BorderColor := DP_COLOR_BORDER;
    if Focused or ((FEditor <> nil) and FEditor.Focused) or
       (Assigned(FMenu) and PlayerMenuShows(FMenu)) then BorderColor := DP_COLOR_SCROLL;
    var Brush := TGPSolidBrush.Create(MakeGDIColor(FillColor));
    var Pen := TGPPen.Create(MakeGDIColor(BorderColor));
    try
      G.FillPath(Brush, Path);
      G.DrawPath(Pen, Path);
      Pen.SetColor(MakeGDIColor(DP_COLOR_TEXT));
      Pen.SetWidth(CurrentPPI / 96);
      Pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
      var ArrowX := Width - MulDiv(15, CurrentPPI, 96);
      // Arabic: the text starts on the right, the arrow closes the field on the left.
      if UseRightToLeftReading and (FEditor = nil) then ArrowX := Width - ArrowX;
      G.TranslateTransform(ArrowX, Height / 2);
      G.RotateTransform(FArrowAngle);
      var Scale := CurrentPPI / 96;
      G.DrawLine(Pen, -4*Scale, -2*Scale, 0, 2*Scale);
      G.DrawLine(Pen, 0, 2*Scale, 4*Scale, -2*Scale);
    finally
      Pen.Free;
      Brush.Free;
    end;
  finally
    Path.Free;
    G.Free;
  end;
  if (FEditor <> nil) or (FItemIndex < 0) or (FItemIndex >= FItems.Count) then Exit;
  var Value := Translate(FItems[FItemIndex]);
  Canvas.Font.Assign(Font);
  Canvas.Font.Color := DP_COLOR_TEXT;
  if not Enabled then Canvas.Font.Color := DP_COLOR_MUTED;
  SetBkMode(Canvas.Handle, TRANSPARENT);
  R := Rect(MulDiv(10, CurrentPPI, 96), 0, Width - MulDiv(26, CurrentPPI, 96), Height);
  var Flags: Cardinal := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
  if UseRightToLeftReading then
  begin
    Flags := Flags or DT_RIGHT or ReadingOrder(Value);
    R := Rect(Width - R.Right, 0, Width - R.Left, Height);
  end;
  DrawText(Canvas.Handle, PChar(Value), Length(Value), R, Flags);
end;

initialization
  System.Classes.RegisterClass(TPlayerDropList);

end.
