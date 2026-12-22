{ Native GDI+ paths generated from a selected subset of Lucide SVG icons.
  Sources: https://github.com/lucide-icons/lucide/tree/main/icons
  License: ISC with MIT attribution for Feather-derived assets.
  This unit contains geometry only; no icon fonts or runtime SVG engine. }
unit PremiumIcons;

interface

uses Winapi.GDIPAPI, Winapi.GDIPOBJ;

type
  TPremiumGlyph = (
    pgSettings2,
    pgCirclePlay,
    pgMonitor,
    pgVolume2,
    pgCaptions,
    pgNetwork,
    pgFolder,
    pgSlidersHorizontal,
    pgAudioLines,
    pgType,
    pgAudioWaveform,
    pgImage,
    pgClock,
    pgDownload,
    pgHouse,
    pgTV,
    pgFilm,
    pgClapperboard,
    pgHeart,
    pgRadioTower,
    pgUserRound,
    pgGrid2x2,
    pgStar,
    pgListVideo,
    pgChevronLeft,
    pgChevronRight,
    pgChevronDown,
    pgPanelLeft,
    pgMenu,
    pgX,
    pgSquare,
    pgMinimize2,
    pgMinus, pgPlay, pgPause, pgStop, pgSkipBack, pgSkipForward, pgRewind, pgFastForward);

procedure DrawPremiumGlyph(G: TGPGraphics; Glyph: TPremiumGlyph;
  CX, CY, Size: Single; Ink: TGPColor; Filled: Boolean = False; Stroke: Single = 2.0);

implementation

var
  GPaths: array[TPremiumGlyph] of TGPGraphicsPath;

function CreateGlyphPath(Glyph: TPremiumGlyph): TGPGraphicsPath;
begin
  Result := TGPGraphicsPath.Create;
  case Glyph of
    pgMinus: Result.AddLine(5.0, 12.0, 19.0, 12.0);
    pgPlay: begin
      Result.AddLine(6,3,20,12); Result.AddLine(20,12,6,21); Result.CloseFigure;
    end;
    pgPause: begin
      Result.AddRectangle(MakeRect(6,4,4,16));
      Result.AddRectangle(MakeRect(14,4,4,16));
    end;
    pgStop: Result.AddRectangle(MakeRect(5,5,14,14));
    pgSkipBack, pgSkipForward, pgRewind, pgFastForward: begin
      var Backward := Glyph in [pgSkipBack,pgRewind];
      var Step := Glyph in [pgSkipBack,pgSkipForward];
      for var I := 0 to Ord(not Step) do
      begin
        var Edge := 3+I*9;
        var Tip := Edge+8;
        if Step then begin Edge := 8; Tip := 20; end;
        if Backward then begin Edge := 24-Edge; Tip := 24-Tip; end;
        Result.StartFigure;
        Result.AddLine(Edge,5,Tip,12); Result.AddLine(Tip,12,Edge,19);
        Result.CloseFigure;
      end;
      if Step then
      begin
        var Bar := 21;
        if Backward then Bar := 3;
        Result.StartFigure;
        Result.AddLine(Bar,5,Bar,19);
      end;
    end;
    pgSettings2: begin
      Result.StartFigure;
      Result.AddLine(14.0, 17.0, 5.0, 17.0);
      Result.StartFigure;
      Result.AddLine(19.0, 7.0, 10.0, 7.0);
      Result.StartFigure;
      Result.AddEllipse(14.0, 14.0, 6.0, 6.0);
      Result.StartFigure;
      Result.AddEllipse(4.0, 4.0, 6.0, 6.0);
    end;
    pgCirclePlay: begin
      Result.StartFigure;
      Result.AddBezier(9.0, 9.003, 8.99891, 8.64167, 9.19283, 8.30785, 9.50726, 8.1298);
      Result.AddBezier(9.50726, 8.1298, 9.82168, 7.95176, 10.2077, 7.95719, 10.517, 8.144);
      Result.AddLine(10.517, 8.144, 15.514, 11.141);
      Result.AddBezier(15.514, 11.141, 15.81663, 11.32137, 16.00202, 11.64769, 16.00202, 12.0);
      Result.AddBezier(16.00202, 12.0, 16.00202, 12.35231, 15.81663, 12.67863, 15.514, 12.859);
      Result.AddLine(15.514, 12.859, 10.517, 15.856);
      Result.AddBezier(10.517, 15.856, 10.20755, 16.04291, 9.82131, 16.04824, 9.50682, 15.86995);
      Result.AddBezier(9.50682, 15.86995, 9.19233, 15.69166, 8.99855, 15.35751, 9.0, 14.996);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddEllipse(2.0, 2.0, 20.0, 20.0);
    end;
    pgMonitor: begin
      Result.StartFigure;
      Result.AddArc(18.0, 3.0, 4.0, 4.0, 270.0, 90.0);
      Result.AddArc(18.0, 13.0, 4.0, 4.0, 0.0, 90.0);
      Result.AddArc(2.0, 13.0, 4.0, 4.0, 90.0, 90.0);
      Result.AddArc(2.0, 3.0, 4.0, 4.0, 180.0, 90.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddLine(8.0, 21.0, 16.0, 21.0);
      Result.StartFigure;
      Result.AddLine(12.0, 17.0, 12.0, 21.0);
    end;
    pgVolume2: begin
      Result.StartFigure;
      Result.AddBezier(11.0, 4.702, 10.99959, 4.41717, 10.82783, 4.16057, 10.56465, 4.05163);
      Result.AddBezier(10.56465, 4.05163, 10.30148, 3.94268, 9.99861, 4.0028, 9.797, 4.204);
      Result.AddLine(9.797, 4.204, 6.413, 7.587);
      Result.AddBezier(6.413, 7.587, 6.14921, 7.85237, 5.79017, 8.0011, 5.416, 8.0);
      Result.AddLine(5.416, 8.0, 3.0, 8.0);
      Result.AddBezier(3.0, 8.0, 2.44772, 8.0, 2.0, 8.44772, 2.0, 9.0);
      Result.AddLine(2.0, 9.0, 2.0, 15.0);
      Result.AddBezier(2.0, 15.0, 2.0, 15.55228, 2.44772, 16.0, 3.0, 16.0);
      Result.AddLine(3.0, 16.0, 5.416, 16.0);
      Result.AddBezier(5.416, 16.0, 5.79017, 15.9989, 6.14921, 16.14763, 6.413, 16.413);
      Result.AddLine(6.413, 16.413, 9.796, 19.797);
      Result.AddBezier(9.796, 19.797, 9.99765, 19.99904, 10.30123, 20.05955, 10.56492, 19.95026);
      Result.AddBezier(10.56492, 19.95026, 10.82862, 19.84097, 11.0004, 19.58345, 11.0, 19.298);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddBezier(16.0, 9.0, 17.33333, 10.77778, 17.33333, 13.22222, 16.0, 15.0);
      Result.StartFigure;
      Result.AddBezier(19.364, 18.364, 21.05185, 16.67617, 22.00008, 14.38697, 22.00008, 12.0);
      Result.AddBezier(22.00008, 12.0, 22.00008, 9.61303, 21.05185, 7.32383, 19.364, 5.636);
    end;
    pgCaptions: begin
      Result.StartFigure;
      Result.AddArc(17.0, 5.0, 4.0, 4.0, 270.0, 90.0);
      Result.AddArc(17.0, 15.0, 4.0, 4.0, 0.0, 90.0);
      Result.AddArc(3.0, 15.0, 4.0, 4.0, 90.0, 90.0);
      Result.AddArc(3.0, 5.0, 4.0, 4.0, 180.0, 90.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddLine(7.0, 15.0, 11.0, 15.0);
      Result.StartFigure;
      Result.AddLine(15.0, 15.0, 17.0, 15.0);
      Result.StartFigure;
      Result.AddLine(7.0, 11.0, 9.0, 11.0);
      Result.StartFigure;
      Result.AddLine(13.0, 11.0, 17.0, 11.0);
    end;
    pgNetwork: begin
      Result.StartFigure;
      Result.AddArc(20.0, 16.0, 2.0, 2.0, 270.0, 90.0);
      Result.AddArc(20.0, 20.0, 2.0, 2.0, 0.0, 90.0);
      Result.AddArc(16.0, 20.0, 2.0, 2.0, 90.0, 90.0);
      Result.AddArc(16.0, 16.0, 2.0, 2.0, 180.0, 90.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddArc(6.0, 16.0, 2.0, 2.0, 270.0, 90.0);
      Result.AddArc(6.0, 20.0, 2.0, 2.0, 0.0, 90.0);
      Result.AddArc(2.0, 20.0, 2.0, 2.0, 90.0, 90.0);
      Result.AddArc(2.0, 16.0, 2.0, 2.0, 180.0, 90.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddArc(13.0, 2.0, 2.0, 2.0, 270.0, 90.0);
      Result.AddArc(13.0, 6.0, 2.0, 2.0, 0.0, 90.0);
      Result.AddArc(9.0, 6.0, 2.0, 2.0, 90.0, 90.0);
      Result.AddArc(9.0, 2.0, 2.0, 2.0, 180.0, 90.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddLine(5.0, 16.0, 5.0, 13.0);
      Result.AddBezier(5.0, 13.0, 5.0, 12.44772, 5.44772, 12.0, 6.0, 12.0);
      Result.AddLine(6.0, 12.0, 18.0, 12.0);
      Result.AddBezier(18.0, 12.0, 18.55228, 12.0, 19.0, 12.44772, 19.0, 13.0);
      Result.AddLine(19.0, 13.0, 19.0, 16.0);
      Result.StartFigure;
      Result.AddLine(12.0, 12.0, 12.0, 8.0);
    end;
    pgFolder: begin
      Result.StartFigure;
      Result.AddBezier(20.0, 20.0, 21.10457, 20.0, 22.0, 19.10457, 22.0, 18.0);
      Result.AddLine(22.0, 18.0, 22.0, 8.0);
      Result.AddBezier(22.0, 8.0, 22.0, 6.89543, 21.10457, 6.0, 20.0, 6.0);
      Result.AddLine(20.0, 6.0, 12.1, 6.0);
      Result.AddBezier(12.1, 6.0, 11.42033, 6.00666, 10.7838, 5.66768, 10.41, 5.1);
      Result.AddLine(10.41, 5.1, 9.6, 3.9);
      Result.AddBezier(9.6, 3.9, 9.23008, 3.33828, 8.60259, 3.00011, 7.93, 3.0);
      Result.AddLine(7.93, 3.0, 4.0, 3.0);
      Result.AddBezier(4.0, 3.0, 2.89543, 3.0, 2.0, 3.89543, 2.0, 5.0);
      Result.AddLine(2.0, 5.0, 2.0, 18.0);
      Result.AddBezier(2.0, 18.0, 2.0, 19.10457, 2.89543, 20.0, 4.0, 20.0);
      Result.CloseFigure;
    end;
    pgSlidersHorizontal: begin
      Result.StartFigure;
      Result.AddLine(10.0, 5.0, 3.0, 5.0);
      Result.StartFigure;
      Result.AddLine(12.0, 19.0, 3.0, 19.0);
      Result.StartFigure;
      Result.AddLine(14.0, 3.0, 14.0, 7.0);
      Result.StartFigure;
      Result.AddLine(16.0, 17.0, 16.0, 21.0);
      Result.StartFigure;
      Result.AddLine(21.0, 12.0, 12.0, 12.0);
      Result.StartFigure;
      Result.AddLine(21.0, 19.0, 16.0, 19.0);
      Result.StartFigure;
      Result.AddLine(21.0, 5.0, 14.0, 5.0);
      Result.StartFigure;
      Result.AddLine(8.0, 10.0, 8.0, 14.0);
      Result.StartFigure;
      Result.AddLine(8.0, 12.0, 3.0, 12.0);
    end;
    pgAudioLines: begin
      Result.StartFigure;
      Result.AddLine(2.0, 10.0, 2.0, 13.0);
      Result.StartFigure;
      Result.AddLine(6.0, 6.0, 6.0, 17.0);
      Result.StartFigure;
      Result.AddLine(10.0, 3.0, 10.0, 21.0);
      Result.StartFigure;
      Result.AddLine(14.0, 8.0, 14.0, 15.0);
      Result.StartFigure;
      Result.AddLine(18.0, 5.0, 18.0, 18.0);
      Result.StartFigure;
      Result.AddLine(22.0, 10.0, 22.0, 13.0);
    end;
    pgType: begin
      Result.StartFigure;
      Result.AddLine(12.0, 4.0, 12.0, 20.0);
      Result.StartFigure;
      Result.AddLine(4.0, 7.0, 4.0, 5.0);
      Result.AddBezier(4.0, 5.0, 4.0, 4.44772, 4.44772, 4.0, 5.0, 4.0);
      Result.AddLine(5.0, 4.0, 19.0, 4.0);
      Result.AddBezier(19.0, 4.0, 19.55228, 4.0, 20.0, 4.44772, 20.0, 5.0);
      Result.AddLine(20.0, 5.0, 20.0, 7.0);
      Result.StartFigure;
      Result.AddLine(9.0, 20.0, 15.0, 20.0);
    end;
    pgAudioWaveform: begin
      Result.StartFigure;
      Result.AddBezier(2.0, 13.0, 3.10457, 13.0, 4.0, 12.10457, 4.0, 11.0);
      Result.AddLine(4.0, 11.0, 4.0, 7.0);
      Result.AddBezier(4.0, 7.0, 4.0, 5.89543, 4.89543, 5.0, 6.0, 5.0);
      Result.AddBezier(6.0, 5.0, 7.10457, 5.0, 8.0, 5.89543, 8.0, 7.0);
      Result.AddLine(8.0, 7.0, 8.0, 20.0);
      Result.AddBezier(8.0, 20.0, 8.0, 21.10457, 8.89543, 22.0, 10.0, 22.0);
      Result.AddBezier(10.0, 22.0, 11.10457, 22.0, 12.0, 21.10457, 12.0, 20.0);
      Result.AddLine(12.0, 20.0, 12.0, 4.0);
      Result.AddBezier(12.0, 4.0, 12.0, 2.89543, 12.89543, 2.0, 14.0, 2.0);
      Result.AddBezier(14.0, 2.0, 15.10457, 2.0, 16.0, 2.89543, 16.0, 4.0);
      Result.AddLine(16.0, 4.0, 16.0, 17.0);
      Result.AddBezier(16.0, 17.0, 16.0, 18.10457, 16.89543, 19.0, 18.0, 19.0);
      Result.AddBezier(18.0, 19.0, 19.10457, 19.0, 20.0, 18.10457, 20.0, 17.0);
      Result.AddLine(20.0, 17.0, 20.0, 13.0);
      Result.AddBezier(20.0, 13.0, 20.0, 11.89543, 20.89543, 11.0, 22.0, 11.0);
    end;
    pgImage: begin
      Result.StartFigure;
      Result.AddArc(17.0, 3.0, 4.0, 4.0, 270.0, 90.0);
      Result.AddArc(17.0, 17.0, 4.0, 4.0, 0.0, 90.0);
      Result.AddArc(3.0, 17.0, 4.0, 4.0, 90.0, 90.0);
      Result.AddArc(3.0, 3.0, 4.0, 4.0, 180.0, 90.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddEllipse(7.0, 7.0, 4.0, 4.0);
      Result.StartFigure;
      Result.AddLine(21.0, 15.0, 17.914, 11.914);
      Result.AddBezier(17.914, 11.914, 17.133, 11.13324, 15.867, 11.13324, 15.086, 11.914);
      Result.AddLine(15.086, 11.914, 6.0, 21.0);
    end;
    pgClock: begin
      Result.StartFigure;
      Result.AddEllipse(2.0, 2.0, 20.0, 20.0);
      Result.StartFigure;
      Result.AddLine(12.0, 6.0, 12.0, 12.0);
      Result.AddLine(12.0, 12.0, 16.0, 14.0);
    end;
    pgDownload: begin
      Result.StartFigure;
      Result.AddLine(12.0, 15.0, 12.0, 3.0);
      Result.StartFigure;
      Result.AddLine(21.0, 15.0, 21.0, 19.0);
      Result.AddBezier(21.0, 19.0, 21.0, 20.10457, 20.10457, 21.0, 19.0, 21.0);
      Result.AddLine(19.0, 21.0, 5.0, 21.0);
      Result.AddBezier(5.0, 21.0, 3.89543, 21.0, 3.0, 20.10457, 3.0, 19.0);
      Result.AddLine(3.0, 19.0, 3.0, 15.0);
      Result.StartFigure;
      Result.AddLine(7.0, 10.0, 12.0, 15.0);
      Result.AddLine(12.0, 15.0, 17.0, 10.0);
    end;
    pgHouse: begin
      Result.StartFigure;
      Result.AddLine(15.0, 21.0, 15.0, 13.0);
      Result.AddBezier(15.0, 13.0, 15.0, 12.44772, 14.55228, 12.0, 14.0, 12.0);
      Result.AddLine(14.0, 12.0, 10.0, 12.0);
      Result.AddBezier(10.0, 12.0, 9.44772, 12.0, 9.0, 12.44772, 9.0, 13.0);
      Result.AddLine(9.0, 13.0, 9.0, 21.0);
      Result.StartFigure;
      Result.AddBezier(3.0, 10.0, 2.99986, 9.41113, 3.25924, 8.85212, 3.709, 8.472);
      Result.AddLine(3.709, 8.472, 10.709, 2.472);
      Result.AddBezier(10.709, 2.472, 11.45439, 1.84203, 12.54561, 1.84203, 13.291, 2.472);
      Result.AddLine(13.291, 2.472, 20.291, 8.472);
      Result.AddBezier(20.291, 8.472, 20.74076, 8.85212, 21.00014, 9.41113, 21.0, 10.0);
      Result.AddLine(21.0, 10.0, 21.0, 19.0);
      Result.AddBezier(21.0, 19.0, 21.0, 20.10457, 20.10457, 21.0, 19.0, 21.0);
      Result.AddLine(19.0, 21.0, 5.0, 21.0);
      Result.AddBezier(5.0, 21.0, 3.89543, 21.0, 3.0, 20.10457, 3.0, 19.0);
      Result.CloseFigure;
    end;
    pgTV: begin
      Result.StartFigure;
      Result.AddLine(17.0, 2.0, 12.0, 7.0);
      Result.AddLine(12.0, 7.0, 7.0, 2.0);
      Result.StartFigure;
      Result.AddArc(18.0, 7.0, 4.0, 4.0, 270.0, 90.0);
      Result.AddArc(18.0, 18.0, 4.0, 4.0, 0.0, 90.0);
      Result.AddArc(2.0, 18.0, 4.0, 4.0, 90.0, 90.0);
      Result.AddArc(2.0, 7.0, 4.0, 4.0, 180.0, 90.0);
      Result.CloseFigure;
    end;
    pgFilm: begin
      Result.StartFigure;
      Result.AddArc(17.0, 3.0, 4.0, 4.0, 270.0, 90.0);
      Result.AddArc(17.0, 17.0, 4.0, 4.0, 0.0, 90.0);
      Result.AddArc(3.0, 17.0, 4.0, 4.0, 90.0, 90.0);
      Result.AddArc(3.0, 3.0, 4.0, 4.0, 180.0, 90.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddLine(7.0, 3.0, 7.0, 21.0);
      Result.StartFigure;
      Result.AddLine(3.0, 7.5, 7.0, 7.5);
      Result.StartFigure;
      Result.AddLine(3.0, 12.0, 21.0, 12.0);
      Result.StartFigure;
      Result.AddLine(3.0, 16.5, 7.0, 16.5);
      Result.StartFigure;
      Result.AddLine(17.0, 3.0, 17.0, 21.0);
      Result.StartFigure;
      Result.AddLine(17.0, 7.5, 21.0, 7.5);
      Result.StartFigure;
      Result.AddLine(17.0, 16.5, 21.0, 16.5);
    end;
    pgClapperboard: begin
      Result.StartFigure;
      Result.AddLine(12.296, 3.464, 15.316, 7.42);
      Result.StartFigure;
      Result.AddLine(20.2, 6.0, 3.0, 11.0);
      Result.AddLine(3.0, 11.0, 2.1, 8.6);
      Result.AddBezier(2.1, 8.6, 1.8, 7.5, 2.4, 6.4, 3.4, 6.1);
      Result.AddLine(3.4, 6.1, 16.9, 2.1);
      Result.AddBezier(16.9, 2.1, 18.0, 1.8, 19.1, 2.4, 19.4, 3.4);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddLine(3.0, 11.0, 21.0, 11.0);
      Result.AddLine(21.0, 11.0, 21.0, 19.0);
      Result.AddBezier(21.0, 19.0, 21.0, 20.10457, 20.10457, 21.0, 19.0, 21.0);
      Result.AddLine(19.0, 21.0, 5.0, 21.0);
      Result.AddBezier(5.0, 21.0, 3.89543, 21.0, 3.0, 20.10457, 3.0, 19.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddLine(6.18, 5.276, 9.28, 9.175);
    end;
    pgHeart: begin
      Result.StartFigure;
      Result.AddBezier(2.0, 9.5, 2.00004, 7.22195, 3.40444, 5.17969, 5.53161, 4.3644);
      Result.AddBezier(5.53161, 4.3644, 7.65877, 3.54911, 10.06839, 4.12954, 11.591, 5.824);
      Result.AddBezier(11.591, 5.824, 11.69689, 5.93722, 11.84498, 6.00148, 12.0, 6.00148);
      Result.AddBezier(12.0, 6.00148, 12.15502, 6.00148, 12.30311, 5.93722, 12.409, 5.824);
      Result.AddBezier(12.409, 5.824, 13.92712, 4.1182, 16.34261, 3.53024, 18.47487, 4.34748);
      Result.AddBezier(18.47487, 4.34748, 20.60714, 5.16473, 22.01088, 7.21651, 22.0, 9.5);
      Result.AddBezier(22.0, 9.5, 22.0, 11.79, 20.5, 13.5, 19.0, 15.0);
      Result.AddLine(19.0, 15.0, 13.508, 20.313);
      Result.AddBezier(13.508, 20.313, 13.13107, 20.74592, 12.58629, 20.99601, 12.01229, 20.99964);
      Result.AddBezier(12.01229, 20.99964, 11.43828, 21.00328, 10.89039, 20.76011, 10.508, 20.332);
      Result.AddLine(10.508, 20.332, 5.0, 15.0);
      Result.AddBezier(5.0, 15.0, 3.5, 13.5, 2.0, 11.8, 2.0, 9.5);
    end;
    pgRadioTower: begin
      Result.StartFigure;
      Result.AddBezier(4.9, 16.1, 1.0, 12.2, 1.0, 5.8, 4.9, 1.9);
      Result.StartFigure;
      Result.AddBezier(7.8, 4.7, 5.84826, 6.72227, 5.51873, 9.81155, 7.0, 12.2);
      Result.StartFigure;
      Result.AddEllipse(10.0, 7.0, 4.0, 4.0);
      Result.StartFigure;
      Result.AddBezier(16.2, 4.8, 18.2, 6.8, 18.46, 9.91, 17.0, 12.27);
      Result.StartFigure;
      Result.AddBezier(19.1, 1.9, 20.97228, 3.76845, 22.02444, 6.30491, 22.02444, 8.95);
      Result.AddBezier(22.02444, 8.95, 22.02444, 11.59509, 20.97228, 14.13155, 19.1, 16.0);
      Result.StartFigure;
      Result.AddLine(9.5, 18.0, 14.5, 18.0);
      Result.StartFigure;
      Result.AddLine(8.0, 22.0, 12.0, 11.0);
      Result.AddLine(12.0, 11.0, 16.0, 22.0);
    end;
    pgUserRound: begin
      Result.StartFigure;
      Result.AddEllipse(7.0, 3.0, 10.0, 10.0);
      Result.StartFigure;
      Result.AddBezier(20.0, 21.0, 20.0, 16.58172, 16.41828, 13.0, 12.0, 13.0);
      Result.AddBezier(12.0, 13.0, 7.58172, 13.0, 4.0, 16.58172, 4.0, 21.0);
    end;
    pgGrid2x2: begin
      Result.StartFigure;
      Result.AddLine(12.0, 3.0, 12.0, 21.0);
      Result.StartFigure;
      Result.AddLine(3.0, 12.0, 21.0, 12.0);
      Result.StartFigure;
      Result.AddArc(17.0, 3.0, 4.0, 4.0, 270.0, 90.0);
      Result.AddArc(17.0, 17.0, 4.0, 4.0, 0.0, 90.0);
      Result.AddArc(3.0, 17.0, 4.0, 4.0, 90.0, 90.0);
      Result.AddArc(3.0, 3.0, 4.0, 4.0, 180.0, 90.0);
      Result.CloseFigure;
    end;
    pgStar: begin
      Result.StartFigure;
      Result.AddBezier(11.525, 2.295, 11.61439, 2.11439, 11.79848, 2.00011, 12.0, 2.00011);
      Result.AddBezier(12.0, 2.00011, 12.20152, 2.00011, 12.38561, 2.11439, 12.475, 2.295);
      Result.AddLine(12.475, 2.295, 14.785, 6.974);
      Result.AddBezier(14.785, 6.974, 15.0935, 7.59948, 15.68989, 8.03323, 16.38, 8.134);
      Result.AddLine(16.38, 8.134, 21.546, 8.89);
      Result.AddBezier(21.546, 8.89, 21.74568, 8.91893, 21.91162, 9.05873, 21.97402, 9.25061);
      Result.AddBezier(21.97402, 9.25061, 22.03642, 9.44248, 21.98446, 9.65314, 21.84, 9.794);
      Result.AddLine(21.84, 9.794, 18.104, 13.432);
      Result.AddBezier(18.104, 13.432, 17.60339, 13.91912, 17.37485, 14.62157, 17.493, 15.31);
      Result.AddLine(17.493, 15.31, 18.375, 20.45);
      Result.AddBezier(18.375, 20.45, 18.41025, 20.64962, 18.32856, 20.85187, 18.16454, 20.971);
      Result.AddBezier(18.16454, 20.971, 18.00053, 21.09012, 17.78293, 21.10527, 17.604, 21.01);
      Result.AddLine(17.604, 21.01, 12.986, 18.582);
      Result.AddBezier(12.986, 18.582, 12.36841, 18.25732, 11.63059, 18.25732, 11.013, 18.582);
      Result.AddLine(11.013, 18.582, 6.396, 21.01);
      Result.AddBezier(6.396, 21.01, 6.21714, 21.10469, 5.99997, 21.08925, 5.8363, 20.97022);
      Result.AddBezier(5.8363, 20.97022, 5.67262, 20.85119, 5.59103, 20.64933, 5.626, 20.45);
      Result.AddLine(5.626, 20.45, 6.507, 15.311);
      Result.AddBezier(6.507, 15.311, 6.6255, 14.62224, 6.39693, 13.91934, 5.896, 13.432);
      Result.AddLine(5.896, 13.432, 2.16, 9.795);
      Result.AddBezier(2.16, 9.795, 2.01431, 9.65429, 1.96156, 9.44285, 2.02408, 9.25019);
      Result.AddBezier(2.02408, 9.25019, 2.0866, 9.05754, 2.25345, 8.91736, 2.454, 8.889);
      Result.AddLine(2.454, 8.889, 7.619, 8.134);
      Result.AddBezier(7.619, 8.134, 8.30985, 8.03384, 8.90711, 7.60001, 9.216, 6.974);
      Result.CloseFigure;
    end;
    pgListVideo: begin
      Result.StartFigure;
      Result.AddLine(21.0, 5.0, 3.0, 5.0);
      Result.StartFigure;
      Result.AddLine(10.0, 12.0, 3.0, 12.0);
      Result.StartFigure;
      Result.AddLine(10.0, 19.0, 3.0, 19.0);
      Result.StartFigure;
      Result.AddBezier(15.0, 12.003, 14.99891, 11.64167, 15.19283, 11.30785, 15.50726, 11.1298);
      Result.AddBezier(15.50726, 11.1298, 15.82168, 10.95176, 16.2077, 10.95719, 16.517, 11.144);
      Result.AddLine(16.517, 11.144, 21.514, 14.141);
      Result.AddBezier(21.514, 14.141, 21.81663, 14.32137, 22.00202, 14.64769, 22.00202, 15.0);
      Result.AddBezier(22.00202, 15.0, 22.00202, 15.35231, 21.81663, 15.67863, 21.514, 15.859);
      Result.AddLine(21.514, 15.859, 16.517, 18.856);
      Result.AddBezier(16.517, 18.856, 16.20755, 19.04291, 15.82131, 19.04824, 15.50682, 18.86995);
      Result.AddBezier(15.50682, 18.86995, 15.19233, 18.69166, 14.99855, 18.35751, 15.0, 17.996);
      Result.CloseFigure;
    end;
    pgChevronLeft: begin
      Result.StartFigure;
      Result.AddLine(15.0, 18.0, 9.0, 12.0);
      Result.AddLine(9.0, 12.0, 15.0, 6.0);
    end;
    pgChevronRight: begin
      Result.StartFigure;
      Result.AddLine(9.0, 18.0, 15.0, 12.0);
      Result.AddLine(15.0, 12.0, 9.0, 6.0);
    end;
    pgChevronDown: begin
      Result.StartFigure;
      Result.AddLine(6.0, 9.0, 12.0, 15.0);
      Result.AddLine(12.0, 15.0, 18.0, 9.0);
    end;
    pgPanelLeft: begin
      Result.StartFigure;
      Result.AddArc(17.0, 3.0, 4.0, 4.0, 270.0, 90.0);
      Result.AddArc(17.0, 17.0, 4.0, 4.0, 0.0, 90.0);
      Result.AddArc(3.0, 17.0, 4.0, 4.0, 90.0, 90.0);
      Result.AddArc(3.0, 3.0, 4.0, 4.0, 180.0, 90.0);
      Result.CloseFigure;
      Result.StartFigure;
      Result.AddLine(9.0, 3.0, 9.0, 21.0);
    end;
    pgMenu: begin
      Result.StartFigure;
      Result.AddLine(4.0, 5.0, 20.0, 5.0);
      Result.StartFigure;
      Result.AddLine(4.0, 12.0, 20.0, 12.0);
      Result.StartFigure;
      Result.AddLine(4.0, 19.0, 20.0, 19.0);
    end;
    pgX: begin
      Result.StartFigure;
      Result.AddLine(18.0, 6.0, 6.0, 18.0);
      Result.StartFigure;
      Result.AddLine(6.0, 6.0, 18.0, 18.0);
    end;
    pgSquare: begin
      Result.StartFigure;
      Result.AddArc(17.0, 3.0, 4.0, 4.0, 270.0, 90.0);
      Result.AddArc(17.0, 17.0, 4.0, 4.0, 0.0, 90.0);
      Result.AddArc(3.0, 17.0, 4.0, 4.0, 90.0, 90.0);
      Result.AddArc(3.0, 3.0, 4.0, 4.0, 180.0, 90.0);
      Result.CloseFigure;
    end;
    pgMinimize2: begin
      Result.StartFigure;
      Result.AddLine(14.0, 10.0, 21.0, 3.0);
      Result.StartFigure;
      Result.AddLine(20.0, 10.0, 14.0, 10.0);
      Result.AddLine(14.0, 10.0, 14.0, 4.0);
      Result.StartFigure;
      Result.AddLine(3.0, 21.0, 10.0, 14.0);
      Result.StartFigure;
      Result.AddLine(4.0, 14.0, 10.0, 14.0);
      Result.AddLine(10.0, 14.0, 10.0, 20.0);
    end;
  end;
end;

procedure DrawPremiumGlyph(G: TGPGraphics; Glyph: TPremiumGlyph;
  CX, CY, Size: Single; Ink: TGPColor; Filled: Boolean; Stroke: Single);
var
  State: GraphicsState;
  Pen: TGPPen;
  Brush: TGPSolidBrush;
begin
  if (G = nil) or (Size <= 0) then Exit;
  if GPaths[Glyph] = nil then GPaths[Glyph] := CreateGlyphPath(Glyph);
  State := G.Save;
  try
    G.TranslateTransform(CX - Size * 0.5, CY - Size * 0.5);
    G.ScaleTransform(Size / 24.0, Size / 24.0);
    if Filled then
    begin
      Brush := TGPSolidBrush.Create(Ink);
      try G.FillPath(Brush, GPaths[Glyph]); finally Brush.Free; end;
    end;
    Pen := TGPPen.Create(Ink, Stroke);
    try
      Pen.SetStartCap(LineCapRound);
      Pen.SetEndCap(LineCapRound);
      Pen.SetLineJoin(LineJoinRound);
      G.DrawPath(Pen, GPaths[Glyph]);
    finally Pen.Free; end;
  finally G.Restore(State); end;
end;

procedure FreePremiumGlyphPaths;
var
  Glyph: TPremiumGlyph;
begin
  for Glyph := Low(TPremiumGlyph) to High(TPremiumGlyph) do
    GPaths[Glyph].Free;
end;

initialization

finalization
  FreePremiumGlyphPaths;

end.
