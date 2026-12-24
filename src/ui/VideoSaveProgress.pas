unit VideoSaveProgress;

interface

uses PromptWindows, CurvedControls, System.SysUtils, System.Classes, Vcl.Graphics, OnlineVideoSave;

type
  TVideoSaveProgress = class(TPromptWindow)
  private
    FPercent: Integer; // -1 before the first figure
    FFailed: Boolean;
    FWords: string;
    FCancel, FRetry: TPlayerTextButton;
    FRetryAction: TProc;
    procedure RetryClick(Sender: TObject);
    procedure CancelClick(Sender: TObject);
    procedure CancelOnClose(Sender: TObject; var CanClose: Boolean);
    procedure Say(const Words: string);
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    Task: IOnlineVideoSave;
    constructor Create(AOwner: TComponent); override;
    procedure UpdateProgress(Percent, RemainingSeconds: Integer);
    procedure RequestCancel;
    procedure BeginAttempt;
    procedure ShowInterrupted(const Retry: TProc);
  end;

implementation

uses Winapi.Windows, Winapi.GDIPAPI, Winapi.GDIPOBJ, System.Types, System.Math, PremiumParts, PlayerDialogs, PlayerLanguage, IconSets;

constructor TVideoSaveProgress.Create(AOwner: TComponent);
begin
  CreatePrompt(AOwner, Translate('Saving YouTube Video'), 360);
  FPercent := -1;
  FWords := Translate('Connecting...');
  FCancel := Answer('Cancel', False, 0);
  FCancel.OnClick := CancelClick;
  FRetry := Answer('Retry', True, 0);
  FRetry.OnClick := RetryClick;
  FRetry.Visible := False;
  OnCloseQuery := CancelOnClose;
  Dress([]);
end;

function TVideoSaveProgress.Arrange: Integer;
begin
  Result := 30 + 104 + 18 + 28;
  if FFailed then Result := 28 + 68 + 16 + 28;
  Inc(Result, Max(20, Tall(FWords, 10, FWide - 56)) + 24);
  Answers(Result, [FCancel, FRetry]);
  Inc(Result, AnswerHeight + 24);
end;

procedure TVideoSaveProgress.DrawSheet(Canvas: TCanvas);
begin
  inherited;
  var Y := 28 + 68 + 16;
  if FFailed then DrawEmblem(Canvas, ugWarning, 28, ptCaution)
  else
  begin
    Y := 30 + 104 + 18;
    var U: Single := CurrentPPI / 96;
    var X: Single := FSheet.Width / 2 - 48 * U;
    var G := SmoothGraphics(Canvas.Handle);
    var Ring := TGPPen.Create(MakeGDIColor(DP_COLOR_TEXT, 24), 7 * U);
    var Done := TGPPen.Create(MakeGDIColor(DP_COLOR_ACCENT), 7 * U);
    try
      Done.SetStartCap(LineCapRound); Done.SetEndCap(LineCapRound);
      G.DrawEllipse(Ring, X, 34 * U, 96 * U, 96 * U);
      if FPercent > 0 then G.DrawArc(Done, X, 34 * U, 96 * U, 96 * U, -90, 3.6 * FPercent);
      if FPercent < 0 then DrawUiGlyph(G, ugDownload, FSheet.Width / 2, 82 * U, 34 * U, MakeGDIColor(DP_COLOR_ACCENT));
    finally Done.Free; Ring.Free; G.Free; end;
    if FPercent >= 0 then DrawWords(Canvas, IntToStr(FPercent) + '%', Spot(28, 60, FWide - 56, 44), 18, DP_COLOR_TEXT, DT_CENTER, True, True);
  end;
  DrawWords(Canvas, Translate('Saving the video'), Spot(28, Y, FWide - 56, 26), 13, DP_COLOR_TEXT, DT_CENTER, True);
  Passage(Canvas, FWords, Spot(28, Y + 28, FWide - 56, 100), 10, DP_COLOR_MUTED);
end;

procedure TVideoSaveProgress.Say(const Words: string);
begin
  FWords := Words;
  FSheet.Invalidate;
end;

procedure TVideoSaveProgress.BeginAttempt;
begin
  FFailed := False;
  FPercent := -1;
  Say(Translate('Connecting...'));
  FRetry.Visible := False;
  FCancel.Caption := Translate('Cancel');
  FCancel.Enabled := True;
  Fit;
end;

procedure TVideoSaveProgress.ShowInterrupted(const Retry: TProc);
begin
  FRetryAction := Retry;
  FFailed := True;
  Say(Translate('The connection was interrupted. The incomplete download was removed.'));
  FCancel.Caption := Translate('Close');
  FCancel.Enabled := True;
  FRetry.Visible := True;
  Fit;
end;

procedure TVideoSaveProgress.RetryClick(Sender: TObject);
begin
  var Retry := FRetryAction;
  FRetryAction := nil;
  if Assigned(Retry) then Retry();
end;

procedure TVideoSaveProgress.UpdateProgress(Percent, RemainingSeconds: Integer);
var
  Estimate: string;
begin
  if not FCancel.Enabled then Exit;
  if Percent < 0 then
  begin
    Say(Translate('Downloading...'));
    Exit;
  end;
  FPercent := Percent;
  if Percent = 100 then
    Say(Translate('100% | Verifying MP4...'))
  else
  begin
    if RemainingSeconds < 0 then Estimate := Translate('Estimating time remaining...')
    else Estimate := Format(Translate('~%d:%.2d remaining'), [RemainingSeconds div 60, RemainingSeconds mod 60]);
    Say(Estimate);
  end;
end;

procedure TVideoSaveProgress.RequestCancel;
begin
  if Task <> nil then Task.Cancel;
  Say(Translate('Cancelling...'));
  FCancel.Enabled := False;
end;

procedure TVideoSaveProgress.CancelClick(Sender: TObject);
begin
  if Task = nil then Close else RequestCancel;
end;

procedure TVideoSaveProgress.CancelOnClose(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := Task = nil;
  if not CanClose then RequestCancel;
end;

end.
