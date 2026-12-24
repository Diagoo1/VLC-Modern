unit BookmarksForm;

interface

uses System.SysUtils, System.Classes, Vcl.Controls, Vcl.Graphics, SheetWindow, PromptWindows, CurvedControls;

type
  TFrmBookmarks = class(TSheetWindow)
  private
    FList: TOptionList;
    FNames: TArray<string>;
    FTimes: TArray<Int64>;
    FAdd: TPlayerTextButton;
    FCurrentTimeMs: Int64;
    procedure AddClick(Sender: TObject);
    procedure Refill;
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    OnJumpToTime: procedure(ATimeMs: Int64) of object;
    constructor Create(AOwner: TComponent); override;
    property CurrentTimeMs: Int64 read FCurrentTimeMs write FCurrentTimeMs;
  end;

var
  FrmBookmarks: TFrmBookmarks;

implementation

uses Winapi.Windows, System.Math, IconSets, PlayerDialogs, PlayerLanguage;

function TimeWords(Value: Int64): string;
begin
  Value := Max(Int64(0), Value) div 1000;
  if Value >= 3600 then Result := Format('%d:%.2d:%.2d', [Value div 3600, Value mod 3600 div 60, Value mod 60])
  else Result := Format('%d:%.2d', [Value div 60, Value mod 60]);
end;

constructor TFrmBookmarks.Create(AOwner: TComponent);
begin
  CreateSheet(AOwner, 'Bookmarks', 540);
  FAdd := NewButton('Add', AddClick);
  FAdd.UseGlyph(ugAdd);
  FAdd.IsAccent := True;
  FList := TOptionList.Create(Self);
  FList.Parent := FSheet;
  FList.OnChoose := procedure(Index: Integer)
    begin
      if Assigned(OnJumpToTime) then OnJumpToTime(FTimes[Index]);
    end;
  FList.OnRemove := procedure(Index: Integer)
    begin
      Delete(FTimes, Index, 1);
      Delete(FNames, Index, 1);
      Refill;
    end;
  Dress([]);
  Refill;
end;

function TFrmBookmarks.Arrange: Integer;
begin
  Strip([FAdd]);
  Place(FList, SheetEdge, StripHigh, FWide - 2 * SheetEdge, 5 * 54 - 6);
  Result := StripHigh + 5 * 54 - 6 + SheetEdge;
end;

procedure TFrmBookmarks.DrawSheet(Canvas: TCanvas);
begin
  if FNames <> nil then DrawStrip(Canvas, Translate('Press a bookmark to go there.'))
  else
  begin
    DrawStrip(Canvas, Translate('Places in the film to come back to.'));
    DrawNothing(Canvas, FList.BoundsRect, ugPin, Translate('No bookmarks yet. Add one where the film is now.'));
  end;
end;

procedure TFrmBookmarks.Refill;
begin
  var Rows: TArray<TOption> := nil;
  for var I := 0 to High(FNames) do
  begin
    var Row := OptionOf(FNames[I], ugPin, I, TimeWords(FTimes[I]));
    Row.Removable := True;
    Rows := Rows + [Row];
  end;
  FList.Fill(Rows);
  FList.Visible := Rows <> nil;
  FSheet.Invalidate;
end;

procedure TFrmBookmarks.AddClick(Sender: TObject);
begin
  var Words := Translate('Bookmark') + ' ' + IntToStr(Length(FNames) + 1);
  if not PlayerInput('Add Bookmark', 'Bookmark description', Words) or (Trim(Words) = '') then Exit;
  // In the order of the film.
  var At := 0;
  while (At < Length(FTimes)) and (FTimes[At] <= FCurrentTimeMs) do Inc(At);
  Insert(FCurrentTimeMs, FTimes, At);
  Insert(Trim(Words), FNames, At);
  Refill;
end;

end.
