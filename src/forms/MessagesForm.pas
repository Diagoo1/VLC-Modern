unit MessagesForm;

interface

uses SheetWindow,
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls,
  Vcl.ExtCtrls, Vcl.Clipbrd, CurvedControls;

type
  TFrmMessages = class(TSheetWindow)
  private
    FCard: TModernCardPanel;
    memoLog: TMemo;
    FCopy, FClear, FSave: TPlayerTextButton;
    procedure CopyClick(Sender: TObject);
    procedure ClearClick(Sender: TObject);
    procedure SaveClick(Sender: TObject);
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure LogMsg(const AMsg: string);
  end;

var
  FrmMessages: TFrmMessages;

procedure GlobalLog(const AMsg: string);

implementation

uses PlayerDialogs, PlayerLanguage, IconSets;

var
  GLogBuffer: TStringList = nil;

procedure GlobalLog(const AMsg: string);
var
  Timestamped: string;
begin
  Timestamped := Format('[%s] %s', [FormatDateTime('hh:nn:ss.zzz', Now), AMsg]);
  if GLogBuffer = nil then
    GLogBuffer := TStringList.Create;

  GLogBuffer.Add(Timestamped);
  if GLogBuffer.Count > 1000 then
    GLogBuffer.Delete(0);

  if Assigned(FrmMessages) and FrmMessages.Visible then
    FrmMessages.memoLog.Lines.Add(Timestamped);
end;

constructor TFrmMessages.Create(AOwner: TComponent);
begin
  CreateSheet(AOwner, 'Messages', 720);
  FSizable := True;
  FHigh := 500;
  FCard := TModernCardPanel.Create(Self);
  FCard.Parent := FSheet;
  FCard.CardColor := DP_COLOR_ELEVATED;
  FCard.BorderColor := DP_COLOR_ELEVATED;
  FCard.CornerRadius := 12;
  memoLog := TMemo.Create(Self);
  memoLog.Parent := FCard;
  memoLog.AlignWithMargins := True;
  memoLog.Margins.SetBounds(12, 10, 6, 10);
  memoLog.Align := alClient;
  memoLog.BorderStyle := bsNone;
  memoLog.ReadOnly := True;
  memoLog.ScrollBars := ssVertical;
  FCopy := NewButton('Copy', CopyClick);
  FCopy.UseGlyph(ugPaste);
  FSave := NewButton('Save', SaveClick);
  FSave.UseGlyph(ugDownload);
  FClear := NewButton('Clear', ClearClick);
  FClear.UseGlyph(ugDelete);
  for var Tool in TArray<TPlayerTextButton>.Create(FCopy, FSave, FClear) do
  begin
    Tool.IconOnly := True;
    Tool.Hint := Tool.Caption;
    Tool.ShowHint := True;
  end;
  ReadsFromLeft(memoLog);
  Dress([]);
  memoLog.Font.Name := 'Consolas';
  memoLog.Font.Size := 9;
  if GLogBuffer <> nil then memoLog.Lines.Assign(GLogBuffer);
end;

function TFrmMessages.Arrange: Integer;
begin
  Place(FCard, SheetEdge - 4, StripHigh, FWide - 2 * SheetEdge + 8, FHigh - StripHigh - SheetEdge + 4);
  Strip([FClear, FSave, FCopy]);
  Result := FHigh;
end;

procedure TFrmMessages.DrawSheet(Canvas: TCanvas);
begin
  DrawStrip(Canvas, Translate('What the player did since it was opened.'));
end;

procedure TFrmMessages.LogMsg(const AMsg: string);
begin
  GlobalLog(AMsg);
end;

procedure TFrmMessages.CopyClick(Sender: TObject);
begin
  Clipboard.AsText := memoLog.Text;
end;

procedure TFrmMessages.ClearClick(Sender: TObject);
begin
  memoLog.Clear;
  if GLogBuffer <> nil then
    GLogBuffer.Clear;
end;

procedure TFrmMessages.SaveClick(Sender: TObject);
begin
  var Dialog := TSaveDialog.Create(Self);
  try
    Dialog.DefaultExt := 'txt';
    Dialog.FileName := 'VLC-Modern-log.txt';
    Dialog.Filter := LocalizeFilter('Text Files (*.txt)|*.txt|All Files (*.*)|*.*');
    if ExecutePlayerFileDialog(Dialog) then memoLog.Lines.SaveToFile(Dialog.FileName, TEncoding.UTF8);
  finally Dialog.Free; end;
end;

initialization

finalization
  if GLogBuffer <> nil then
    GLogBuffer.Free;

end.
