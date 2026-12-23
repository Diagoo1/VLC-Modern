unit DockThemes;
{ Control bar themes: names, sizes, colours and the drawing of each theme's
  progress bar. Classic (0) is the player's own bar and is not drawn here.
  Every theme keeps the same 10 px side padding as the classic bar, so a click
  maps to the same position whatever is drawn. }

interface

uses Winapi.Windows, System.SysUtils, System.Types, System.Math, Vcl.Graphics,
  Winapi.GDIPAPI, Winapi.GDIPOBJ;

type
  TDockStyle = (dsClassic, dsCinematic, dsIslands, dsSingleLine, dsChapters,
    dsDots, dsThickBar, dsSegmented, dsFloatingTime, dsEndTimes, dsWave, dsGroups,
    dsFill, dsBigPlay, dsRuler);

const
  // Menu captions, in TDockStyle order.
  DockStyleNames: array[TDockStyle] of string = ('Classic', 'Minimal Cinema',
    'Three Islands', 'Single Line', 'Chapter Bar', 'Glowing Dots', 'Thick Bar',
    'Chapter Blocks', 'Floating Time', 'Both-end Times', 'Waveform', 'Soft Groups',
    'Fill Capsule', 'Big Play', 'Ruler');
  // Bar host height in logical pixels (the card inside is 12 less).
  DockStyleHeights: array[TDockStyle] of Integer = (98, 86, 96, 66, 110, 96, 108, 100,
    104, 96, 112, 100, 72, 112, 112);
  // Height of the progress control itself.
  DockSeekHeights: array[TDockStyle] of Integer = (24, 18, 24, 24, 36, 24, 30, 30,
    26, 24, 36, 24, 24, 24, 36);

type
  TDockSeekInfo = record
    Position, Buffered: Single;
    TotalMs: Int64;
    Markers: TArray<Single>;
    Names: TArray<string>;
    PPI: Integer;
    Hover: Single; // 0..1, eases in while the pointer is on the bar
    RightToLeft: Boolean;
    Track, Text: TColor; // unplayed track and text colour of the bar underneath
    FontName: string;
  end;

function DockClock(Ms: Int64): string;
procedure PaintDockSeek(Canvas: TCanvas; W, H: Integer; Style: TDockStyle; const Info: TDockSeekInfo);

implementation

// Themes change the shape only; colours are the player's own.
uses CurvedControls;

function DockClock(Ms: Int64): string;
begin
  var Seconds := Max(Int64(0), Ms) div 1000;
  if Seconds >= 3600 then
    Result := Format('%d:%.2d:%.2d', [Seconds div 3600, Seconds mod 3600 div 60, Seconds mod 60])
  else
    Result := Format('%.2d:%.2d', [Seconds div 60, Seconds mod 60]);
end;

function Argb(Colour: TColor; Alpha: Byte = 255): Cardinal;
begin
  var C := ColorToRGB(Colour);
  Result := MakeColor(Alpha, GetRValue(C), GetGValue(C), GetBValue(C));
end;

procedure RoundedBar(G: TGPGraphics; Brush: TGPBrush; X, Y, W, H, Radius: Single);
begin
  if (W <= 0) or (H <= 0) then Exit;
  var D := Min(Radius * 2, Min(W, H));
  if D < 1 then begin G.FillRectangle(Brush, X, Y, W, H); Exit; end;
  var Path := TGPGraphicsPath.Create;
  try
    Path.AddArc(X, Y, D, D, 180, 90);
    Path.AddArc(X + W - D, Y, D, D, 270, 90);
    Path.AddArc(X + W - D, Y + H - D, D, D, 0, 90);
    Path.AddArc(X, Y + H - D, D, D, 90, 90);
    Path.CloseFigure;
    G.FillPath(Brush, Path);
  finally Path.Free; end;
end;

procedure PaintDockSeek(Canvas: TCanvas; W, H: Integer; Style: TDockStyle; const Info: TDockSeekInfo);
var
  G: TGPGraphics;
  Played, Rest, White: TGPSolidBrush;
  Left, Track, Mid: Single;

  function S(Value: Single): Single;
  begin Result := Value * Info.PPI / 96; end;

  // The played part of [X, X+Width] (track fractions A..B) on top of the rest.
  procedure Slice(A, B, Y, Height, Radius: Single);
  begin
    var X := Left + Track * A; var Full := Track * (B - A);
    RoundedBar(G, Rest, X, Y, Full, Height, Radius);
    var Done := Track * (Min(B, Info.Position) - A);
    if Done <= 0 then Exit;
    var State := G.Save;
    G.SetClip(MakeRect(X, Y - 1, Min(Done, Full), Height + 2), CombineModeIntersect);
    RoundedBar(G, Played, X, Y, Full, Height, Radius);
    G.Restore(State);
  end;

  // Chapter boundaries, always including the two ends.
  function Edges: TArray<Single>;
  begin
    Result := [0];
    for var M in Info.Markers do
      if (M > Result[High(Result)] + 0.004) and (M < 0.996) then Result := Result + [M];
    Result := Result + [1];
  end;

  function NameAt(Index: Integer; const Start: Single): string;
  begin
    Result := '';
    for var I := 0 to High(Info.Markers) do
      if (Abs(Info.Markers[I] - Start) < 0.004) and (I <= High(Info.Names)) then Exit(Info.Names[I]);
  end;

  procedure Text(const Value: string; const Area: TRect; Colour: TColor; Points: Integer;
    Alignment: Cardinal; Bold: Boolean = False);
  begin
    if (Value = '') or (Area.Width < S(18)) then Exit;
    Canvas.Brush.Style := bsClear;
    Canvas.Font.Name := Info.FontName;
    Canvas.Font.Size := Points;
    if Bold then Canvas.Font.Style := [fsBold] else Canvas.Font.Style := [];
    Canvas.Font.Color := Colour;
    var R := Area;
    var Flags: Cardinal := Alignment or DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
    if Info.RightToLeft then Flags := Flags or DT_RTLREADING;
    DrawText(Canvas.Handle, PChar(Value), -1, R, Flags);
    Canvas.Brush.Style := bsSolid;
  end;

begin
  Left := S(10); Track := W - 2 * S(10);
  if Track <= 0 then Exit;
  Mid := H / 2;
  var Position := EnsureRange(Info.Position, 0.0, 1.0);
  var Current := DockClock(Round(Position * Info.TotalMs));
  var Total := DockClock(Info.TotalMs);
  if Info.TotalMs <= 0 then begin Current := ''; Total := ''; end;
  G := TGPGraphics.Create(Canvas.Handle);
  Played := TGPSolidBrush.Create(Argb(DP_COLOR_ACCENT));
  Rest := TGPSolidBrush.Create(Argb(Info.Track));
  White := TGPSolidBrush.Create(Argb(clWhite));
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias);
    case Style of
      // Thin line that thickens and grows its knob under the pointer.
      dsCinematic, dsIslands, dsSingleLine, dsEndTimes, dsGroups, dsBigPlay:
        begin
          // The cinema bar is monochrome: it uses the text colour, not the accent.
          if Style = dsCinematic then Played.SetColor(Argb(Info.Text));
          var T: Single := S(4); if Style = dsCinematic then T := S(3);
          T := T + (S(6) - T) * Info.Hover;
          Slice(0, 1, Mid - T / 2, T, T / 2);
          var D: Single := S(12) * Info.Hover;
          if D >= 1 then
          begin
            var X := Left + Track * Position;
            G.FillEllipse(Played, X - D / 2, Mid - D / 2, D, D);
            G.FillEllipse(White, X - D / 2 + S(2), Mid - D / 2 + S(2), Max(0.0, D - S(4)), Max(0.0, D - S(4)));
          end;
        end;
      dsChapters:
        begin
          // Current chapter's name on top, its segment outlined below.
          var E := Edges;
          var Tall: Single := S(10) + S(2) * Info.Hover;
          if Length(E) <= 2 then Tall := S(20) + S(2) * Info.Hover;
          // Without chapters there is no title: sit higher so the gaps stay even.
          var Centre: Single := S(27); if Length(E) <= 2 then Centre := S(18);
          var Y: Single := Centre - Tall / 2;
          for var I := 0 to High(E) - 1 do
          begin
            var Gap := 0.0;
            if I < High(E) - 1 then Gap := Min((E[I + 1] - E[I]) / 2, S(4) / Track);
            Slice(E[I], E[I + 1] - Gap, Y, Tall, S(4));
            if (Length(E) > 2) and (Position >= E[I]) and ((Position < E[I + 1]) or (I = High(E) - 1)) then
            begin
              var Ring := TGPPen.Create(Argb(DP_COLOR_ACCENT), S(1));
              try G.DrawRectangle(Ring, Left + Track * E[I] - S(2), Y - S(3), Track * (E[I + 1] - Gap - E[I]) + S(4), Tall + S(6));
              finally Ring.Free; end;
              var Align: Cardinal := DT_LEFT; if Info.RightToLeft then Align := DT_RIGHT;
              Text(NameAt(I, E[I]), Rect(Round(Left), 0, Round(Left + Track), Round(S(18))), Info.Text, 9, Align);
            end;
          end;
        end;
      dsDots:
        begin
          var Count := EnsureRange(Round(Track / S(12)), 12, 42);
          var Current1 := Min(Count - 1, Trunc(Position * Count));
          var Dim := TGPSolidBrush.Create(Argb(Info.Text, 56));
          var Lit := TGPSolidBrush.Create(Argb(DP_COLOR_ACCENT));
          var Glow := TGPSolidBrush.Create(Argb(DP_COLOR_ACCENT, 60));
          try
            for var I := 0 to Count - 1 do
            begin
              var X := Left + Track * (I + 0.5) / Count;
              if I = Current1 then
              begin
                G.FillEllipse(Glow, X - S(7), Mid - S(7), S(14), S(14));
                G.FillEllipse(Lit, X - S(4.2), Mid - S(4.2), S(8.4), S(8.4));
              end
              else if I < Current1 then
              begin
                G.FillEllipse(Glow, X - S(4), Mid - S(4), S(8), S(8));
                G.FillEllipse(Lit, X - S(2.5), Mid - S(2.5), S(5), S(5));
              end
              else G.FillEllipse(Dim, X - S(2), Mid - S(2), S(4), S(4));
            end;
          finally Glow.Free; Lit.Free; Dim.Free; end;
        end;
      dsThickBar:
        begin
          Slice(0, 1, Mid - S(13.5), S(27), S(13.5));
          // Both times are redrawn in the background colour where the fill has
          // passed, so a digit half covered stays readable.
          var Y0 := Round(Mid - S(13)); var Y1 := Round(Mid + S(13));
          var First := Rect(Round(Left + S(9)), Y0, Round(Left + S(90)), Y1);
          var Last := Rect(Round(Left + Track - S(90)), Y0, Round(Left + Track - S(9)), Y1);
          Text(Current, First, Info.Text, 9, DT_LEFT, True);
          Text(Total, Last, Info.Text, 9, DT_RIGHT, True);
          var State := SaveDC(Canvas.Handle);
          IntersectClipRect(Canvas.Handle, 0, 0, Round(Left + Track * Position), H);
          Text(Current, First, DP_COLOR_BG, 9, DT_LEFT, True);
          Text(Total, Last, DP_COLOR_BG, 9, DT_RIGHT, True);
          RestoreDC(Canvas.Handle, State);
        end;
      dsSegmented:
        begin
          // Equal blocks; the one being played stands taller.
          var Count := EnsureRange(Round(Track / S(14)), 12, 36);
          var Current1 := Min(Count - 1, Trunc(Position * Count));
          var Step := Track / Count;
          for var I := 0 to Count - 1 do
          begin
            var Tall: Single := S(11) + S(2) * Info.Hover;
            if I = Current1 then Tall := S(17);
            var Brush := Rest;
            if I <= Current1 then Brush := Played;
            RoundedBar(G, Brush, Left + I * Step + S(1.5), Mid - Tall / 2, Max(1.0, Step - S(3)), Tall, S(2));
          end;
        end;
      // Sixty marks, a taller one every tenth with its time under it.
      dsRuler:
        begin
          for var I := 0 to 60 do
          begin
            var Tall: Single := S(9); if I mod 10 = 0 then Tall := S(17);
            var Brush := Rest;
            if (Info.TotalMs > 0) and (I / 60 <= Position) then Brush := Played;
            RoundedBar(G, Brush, Left + Track * I / 60 - S(1.25), S(9) - Tall / 2, S(2.5), Tall + S(2) * Info.Hover, S(1.25));
          end;
          if Info.TotalMs > 0 then
            for var I := 0 to 6 do
            begin
              var X := Round(Left + Track * I / 6);
              var Box := Rect(X - Round(S(30)), Round(S(20)), X + Round(S(30)), H);
              var Align: Cardinal := DT_CENTER;
              if I = 0 then begin Box := Rect(Round(Left), Box.Top, Round(Left + S(60)), H); Align := DT_LEFT; end;
              if I = 6 then begin Box := Rect(Round(Left + Track - S(60)), Box.Top, Round(Left + Track), H); Align := DT_RIGHT; end;
              Text(DockClock(Info.TotalMs * I div 6), Box, Info.Text, 8, Align);
            end;
        end;
      // A fixed wave shape: analysing the real file would cost CPU.
      dsWave:
        begin
          var Count := EnsureRange(Round(Track / S(8)), 20, 140);
          var Step := Track / Count;
          for var I := 0 to Count - 1 do
          begin
            var Tall: Single := S(6) + S(22) * Abs(Sin(I * 0.37) * Cos(I * 0.11)) + S(2) * Info.Hover;
            var Brush := Rest;
            if (I + 0.5) / Count <= Position then Brush := Played;
            RoundedBar(G, Brush, Left + I * Step + Step / 4, Mid - Tall / 2, Max(1.0, Step / 2), Tall, Step / 4);
          end;
        end;
      dsFloatingTime:
        begin
          Slice(0, 1, Mid - S(6), S(12), S(6));
          if Info.TotalMs > 0 then
          begin
          var Width: Single := S(56);
          if Info.TotalMs >= 3600000 then Width := S(70);
          var X := EnsureRange(Left + Track * Position - Width / 2, 0.0, W - Width);
          RoundedBar(G, White, X, Mid - S(11), Width, S(22), S(11));
          Text(Current, Rect(Round(X), Round(Mid - S(11)), Round(X + Width), Round(Mid + S(11))),
            TColor($00202020), 9, DT_CENTER, True);
          end;
        end;
    end;
  finally White.Free; Rest.Free; Played.Free; G.Free; end;
end;

end.
