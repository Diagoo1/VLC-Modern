unit TrayController;

// Mini player (owner design, two exclusive modes):
//  Mode 1 - any Windows: a notification-area icon. Click = slim bar above the taskbar
//           (prev / play / next / time / seek / volume + song art square); double click =
//           player; middle click = next; right click = menu (shuffle / repeat live there).
//  Mode 2 - Windows 10/11: a widget inside the taskbar (art, title, artist, live level
//           bars from the real audio meter). Click = flyout with art, title, prev, play,
//           next, volume and a seek bar. Falls back to mode 1 when the taskbar can't host it.
// The volume icon opens a small vertical popup (slider + mute).
// Everything is drawn with GDI+ into per-pixel-alpha layered windows; the level bars
// are sampled ~16 times a second only while playing and visible.

interface

uses Winapi.Windows, Winapi.Messages, Winapi.ShellAPI, System.SysUtils, System.Classes,
  System.Types, System.Math, Vcl.Graphics, Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls,
  Winapi.GDIPAPI, Winapi.GDIPOBJ, CurvedControls;

type
  TTrayNowPlaying = record
    Title, Artist, ArtworkPath, Lyric: string;
    PositionMS, DurationMS: Int64;
    State: Integer; // 0 stopped, 1 playing, 2 paused, 3 opening
    Volume: Integer;
    ShowWidget: Boolean; // taskbar widget wanted now (media loaded; audio, or the player is out of sight)
    Muted: Boolean;
    CanSeek: Boolean;
  end;

  TTrayCallbacks = record
    PlayPause, Next, Previous, Restore, ToggleMute: TProc;
    Menu: TProc<TPoint>;
    Seek: TProc<Int64>;
    SetVolume: TProc<Integer>;
    Level: TFunc<Single>; // current output peak 0..1 (after the equalizer); nil = light simulated motion
  end;

  TTrayController = class;

  TMiniHit = record
    Id: Integer;
    R: TGPRectF;
  end;

  TMiniSurface = class
  private
    FProc: Pointer;
    FHits: TArray<TMiniHit>;
    FNoActivate: Boolean;
    procedure WndProc(var Msg: TMessage);
    function HitAt(LX, LY: Single): Integer;
  protected
    FWnd: HWND;
    FOwner: TTrayController;
    FW, FH, FScale: Single;
    FHover, FPress: Integer;
    FTracking: Boolean;
    procedure AddHit(Id: Integer; X, Y, W, H: Single);
    procedure Draw(G: TGPGraphics); virtual; abstract;
    procedure MouseDown(Id: Integer; LX, LY: Single); virtual;
    procedure MouseDrag(Id: Integer; LX, LY: Single); virtual;
    procedure MouseUp(Id: Integer; LX, LY: Single); virtual;
    procedure Click(Id: Integer); virtual;
    procedure DoubleClick; virtual;
    procedure MiddleClick; virtual;
    procedure RightClick; virtual;
    procedure Wheel(Delta: Integer); virtual;
    procedure Deactivated(NewActive: HWND); virtual;
    function HitRectScreen(Id: Integer): TRect;
  public
    constructor Create(AOwner: TTrayController; ExStyle, Style: DWORD; Parent: HWND; NoActivate: Boolean);
    destructor Destroy; override;
    procedure Render;
    function PxW: Integer;
    function PxH: Integer;
    function Visible: Boolean;
    function ScreenRect: TRect;
    procedure ShowAt(X, Y: Integer; Activate: Boolean);
    procedure Hide;
    property Handle: HWND read FWnd;
  end;

  // Popups are ordinary VCL windows built from the player's own controls (same icons,
  // round accent play button, hover states, seek bar and volume slider). They never
  // take focus (the taskbar keeps it) and close on a click outside.
  TMiniPopup = class(TForm)
  protected
    FCtl: TTrayController;
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
    procedure Paint; override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    function NewButton(Kind: TIconKind; X, Y, Size: Integer; Accent: Boolean): TModernVectorButton;
    function NewLabel(X, Y, W, H: Integer; Pt: Integer; Bold: Boolean): TLabel;
    procedure ButtonClick(Sender: TObject); virtual;
  public
    constructor CreatePopup(ACtl: TTrayController; W, H: Integer);
    procedure ShowNoActivate(X, Y: Integer);
    procedure HidePopup;
    procedure Apply; virtual;
  end;

  TMiniPlayerPopup = class(TMiniPopup)
  protected
    FPrev, FPlay, FNext, FVolBtn: TModernVectorButton;
    FSeek: TModernSeekBar;
    FPos, FDur, FTitle, FArtist: TLabel;
    FArtBox: TPaintBox;
    procedure SeekTo(Sender: TObject; NewPosition: Single);
    procedure ArtPaint(Sender: TObject);
    procedure ArtClick(Sender: TObject);
    procedure ButtonClick(Sender: TObject); override;
  public
    procedure Apply; override;
  end;

  TMiniBar = class(TMiniPlayerPopup)
  public
    constructor CreateBar(ACtl: TTrayController);
  end;

  TMiniArtTile = class(TMiniPlayerPopup)
  public
    constructor CreateTile(ACtl: TTrayController);
  end;

  TMiniFlyout = class(TMiniPlayerPopup)
  public
    constructor CreateFlyout(ACtl: TTrayController);
  end;

  TMiniVolume = class(TMiniPopup)
  private
    FSlider: TModernVolumeSlider;
    FMute: TModernVectorButton;
    FPct: TLabel;
    procedure VolumeTo(Sender: TObject; Volume: Integer);
  protected
    procedure ButtonClick(Sender: TObject); override;
  public
    Anchor: TMiniPlayerPopup;
    constructor CreateVolume(ACtl: TTrayController);
    procedure Apply; override;
  end;

  TTaskbarWidget = class(TMiniSurface)
  private
    FLevels: array[0..15] of Single;
    FStep: Cardinal;
    FLight: Boolean;
  protected
    procedure Draw(G: TGPGraphics); override;
    procedure Click(Id: Integer); override;
    procedure DoubleClick; override;
    procedure MiddleClick; override;
    procedure RightClick; override;
    procedure Wheel(Delta: Integer); override;
  public
    function PushLevel(V: Single): Boolean; // False once everything has decayed to rest
  end;

  TTrayController = class
  private
    FWnd: HWND;
    FData: TNotifyIconData;
    FAdded: Boolean;
    FIcons: array[0..1] of HICON;
    FShownIcon: Integer;
    FCallbacks: TTrayCallbacks;
    FNow: TTrayNowPlaying;
    FTaskbarCreated: UINT;
    FMode: Integer;
    FWidget: TTaskbarWidget;
    FBar: TMiniBar;
    FTile: TMiniArtTile;
    FFly: TMiniFlyout;
    FVol: TMiniVolume;
    FArtPath: string;
    FArt: TGPBitmap;
    FArtTint: TColor;
    FLastHide: Cardinal;
    FAnimOn: Boolean;
    FPlaceTicks: Integer;
    FPreview: Boolean;
    FSimT: Single;
    FSilent: Integer;
    FWasDown: Boolean;
    FArtTried: string;
    FArtFails: Integer;
    procedure WatchOutside;
    procedure CheckOutside;
    procedure WndProc(var Msg: TMessage);
    procedure AddIcon;
    procedure RemoveIcon;
    procedure SetIcon(Index: Integer);
    function IconRect: TRect;
    procedure LoadArt(const Path: string);
    procedure PlaceWidget;
    procedure UpdateAnim;
    procedure ToggleBar;
    procedure ToggleFlyout;
    procedure ShowVolume(Anchor: TMiniPlayerPopup);
    procedure Popped(S: TObject);
    procedure SetVolumeTo(V: Integer);
    procedure HideAll;
    procedure DoMenu;
  public
    constructor Create(const Callbacks: TTrayCallbacks; Mode: Integer);
    destructor Destroy; override;
    procedure Update(const Now: TTrayNowPlaying);
    property Mode: Integer read FMode;
    function InTaskbar: Boolean;
  end;

function TrayTimeText(Ms: Int64): string;
function TaskbarWidgetSupported: Boolean;

implementation

uses System.Win.Registry, Winapi.Dwmapi, Winapi.ActiveX, PlayerLanguage;

const
  WM_TRAYCALLBACK = WM_USER + 77;
  TRAY_ID = 7701;
  NIN_SELECT = WM_USER + 0;
  NOTIFYICON_VERSION_4 = 4;
  TIMER_CLICK = 1;
  TIMER_PLACE = 2;
  TIMER_ANIM = 3;
  TIMER_OUTSIDE = 4;
  HIT_PREV = 1; HIT_PLAY = 2; HIT_NEXT = 3; HIT_SEEK = 4; HIT_VOL = 5; HIT_ART = 6;
  HIT_TRACK = 7; HIT_MUTE = 8; HIT_BODY = 9;
  MINI_CLASS = 'VLCModernMiniSurface';

type
  TNotifyIconIdentifier = record
    cbSize: DWORD;
    hWnd: HWND;
    uID: UINT;
    guidItem: TGUID;
  end;
  TGlyph = (gNote);

function Shell_NotifyIconGetRect(const Identifier: TNotifyIconIdentifier; out IconLocation: TRect): HRESULT;
  stdcall; external 'shell32.dll' name 'Shell_NotifyIconGetRect' delayed;

var
  ClassRegistered: Boolean = False;

function TaskbarWidgetSupported: Boolean;
begin
  Result := TOSVersion.Check(10);
end;

function TrayTimeText(Ms: Int64): string;
begin
  if Ms < 0 then Ms := 0;
  var S := Ms div 1000;
  if S >= 3600 then Result := Format('%d:%.2d:%.2d', [S div 3600, (S mod 3600) div 60, S mod 60])
  else Result := Format('%d:%.2d', [S div 60, S mod 60]);
end;

{ ---------- drawing helpers ---------- }

function OnAccent: Cardinal;
begin
  if PlayerLightTheme then Result := MakeColor(255, 255, 255, 255) else Result := MakeColor(255, 24, 24, 24);
end;

function ARGB(C: TColor; A: Byte = 255): Cardinal;
begin
  C := ColorToRGB(C);
  Result := MakeColor(A, GetRValue(C), GetGValue(C), GetBValue(C));
end;

function MixColor(A, B: TColor; T: Single): TColor;
begin
  A := ColorToRGB(A); B := ColorToRGB(B);
  Result := RGB(Round(GetRValue(A) + (GetRValue(B) - GetRValue(A)) * T),
    Round(GetGValue(A) + (GetGValue(B) - GetGValue(A)) * T),
    Round(GetBValue(A) + (GetBValue(B) - GetBValue(A)) * T));
end;

function RoundPath(X, Y, W, H, R: Single): TGPGraphicsPath;
begin
  Result := TGPGraphicsPath.Create;
  R := Min(R, Min(W, H) / 2);
  if R <= 0 then begin Result.AddRectangle(MakeRect(X, Y, W, H)); Exit; end;
  var D := R * 2;
  Result.AddArc(X, Y, D, D, 180, 90);
  Result.AddArc(X + W - D, Y, D, D, 270, 90);
  Result.AddArc(X + W - D, Y + H - D, D, D, 0, 90);
  Result.AddArc(X, Y + H - D, D, D, 90, 90);
  Result.CloseFigure;
end;

procedure FillRound(G: TGPGraphics; X, Y, W, H, R: Single; Color: Cardinal; Border: Cardinal = 0);
begin
  var P := RoundPath(X, Y, W, H, R);
  var B := TGPSolidBrush.Create(Color);
  try
    G.FillPath(B, P);
    if Border <> 0 then
    begin
      var Pen := TGPPen.Create(Border, 1);
      try G.DrawPath(Pen, P); finally Pen.Free; end;
    end;
  finally B.Free; P.Free; end;
end;

procedure FillCircle(G: TGPGraphics; CX, CY, R: Single; Color: Cardinal);
begin
  var B := TGPSolidBrush.Create(Color);
  try G.FillEllipse(B, CX - R, CY - R, R * 2, R * 2); finally B.Free; end;
end;

procedure DrawGlyph(G: TGPGraphics; Kind: TGlyph; CX, CY, S: Single; Color: Cardinal);
begin
  var B := TGPSolidBrush.Create(Color);
  var Pen := TGPPen.Create(Color, Max(1.4, S / 9));
  try
    Pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
    var U := S / 16;
    case Kind of
      gNote:
        begin
          G.FillEllipse(B, CX - 6 * U, CY + 1.5 * U, 5 * U, 4 * U);
          G.FillEllipse(B, CX + 2 * U, CY - 0.5 * U, 5 * U, 4 * U);
          G.DrawLine(Pen, CX - 1.4 * U, CY + 3 * U, CX - 1.4 * U, CY - 6 * U);
          G.DrawLine(Pen, CX + 6.6 * U, CY + 1 * U, CX + 6.6 * U, CY - 8 * U);
          G.DrawLine(Pen, CX - 1.4 * U, CY - 6 * U, CX + 6.6 * U, CY - 8 * U);
        end;
    end;
  finally B.Free; Pen.Free; end;
end;

procedure DrawText(G: TGPGraphics; const S: string; X, Y, W, H, Size: Single; Bold: Boolean;
  Color: Cardinal; Align: TStringAlignment = StringAlignmentNear);
begin
  if S = '' then Exit;
  var Style := FontStyleRegular; if Bold then Style := FontStyleBold;
  var F := TGPFont.Create('Segoe UI', Size, Style, UnitPixel);
  var Fmt := TGPStringFormat.Create(StringFormatFlagsNoWrap);
  var B := TGPSolidBrush.Create(Color);
  try
    Fmt.SetAlignment(Align);
    Fmt.SetLineAlignment(StringAlignmentCenter);
    Fmt.SetTrimming(StringTrimmingEllipsisCharacter);
    G.DrawString(S, Length(S), F, MakeRect(X, Y, W, H), Fmt, B);
  finally F.Free; Fmt.Free; B.Free; end;
end;

procedure DrawArt(G: TGPGraphics; Art: TGPBitmap; X, Y, W, H, R: Single; NoteColor: Cardinal; Tile: Cardinal = 0);
// Cover filled through a texture brush so the rounded corners are anti-aliased
// (a clip region would leave jagged corners). No cover: just a music note.
begin
  if Art <> nil then
  begin
    var IW := Art.GetWidth; var IH := Art.GetHeight;
    var Sc := Max(W / IW, H / IH);
    var Br := TGPTextureBrush.Create(Art, WrapModeClamp);
    var P := RoundPath(X, Y, W, H, R);
    try
      Br.TranslateTransform(X + (W - IW * Sc) / 2, Y + (H - IH * Sc) / 2);
      Br.ScaleTransform(Sc, Sc);
      G.FillPath(Br, P);
    finally P.Free; Br.Free; end;
  end
  else
  begin
    // soft see-through tile (like the player's round glass buttons) + music note
    if Tile <> 0 then FillRound(G, X, Y, W, H, R, Tile);
    DrawGlyph(G, gNote, X + W / 2, Y + H / 2, Min(W, H) * 0.5, NoteColor);
  end;
end;

{ ---------- TMiniSurface ---------- }

constructor TMiniSurface.Create(AOwner: TTrayController; ExStyle, Style: DWORD; Parent: HWND; NoActivate: Boolean);
begin
  inherited Create;
  FOwner := AOwner;
  FNoActivate := NoActivate;
  FScale := Screen.PixelsPerInch / 96;
  if not ClassRegistered then
  begin
    var WC: TWndClass;
    FillChar(WC, SizeOf(WC), 0);
    WC.style := CS_DBLCLKS;
    WC.lpfnWndProc := @DefWindowProc;
    WC.hInstance := HInstance;
    WC.hCursor := LoadCursor(0, IDC_ARROW);
    WC.lpszClassName := MINI_CLASS;
    Winapi.Windows.RegisterClass(WC);
    ClassRegistered := True;
  end;
  FWnd := CreateWindowEx(ExStyle or WS_EX_LAYERED, MINI_CLASS, 'VLC Modern', Style, 0, 0, 1, 1, Parent, 0, HInstance, nil);
  FProc := MakeObjectInstance(WndProc);
  if FWnd <> 0 then SetWindowLongPtr(FWnd, GWLP_WNDPROC, LONG_PTR(FProc));
end;

destructor TMiniSurface.Destroy;
begin
  if (FWnd <> 0) and IsWindow(FWnd) then
  begin
    SetWindowLongPtr(FWnd, GWLP_WNDPROC, LONG_PTR(@DefWindowProc));
    DestroyWindow(FWnd);
  end;
  FWnd := 0;
  FreeObjectInstance(FProc);
  inherited;
end;

function TMiniSurface.PxW: Integer; begin Result := Ceil(FW * FScale); end;
function TMiniSurface.PxH: Integer; begin Result := Ceil(FH * FScale); end;

function TMiniSurface.Visible: Boolean;
begin
  Result := (FWnd <> 0) and IsWindowVisible(FWnd);
end;

function TMiniSurface.ScreenRect: TRect;
begin
  if FWnd <> 0 then GetWindowRect(FWnd, Result) else Result := Rect(0, 0, 0, 0);
end;

procedure TMiniSurface.AddHit(Id: Integer; X, Y, W, H: Single);
var Hit: TMiniHit;
begin
  Hit.Id := Id; Hit.R := MakeRect(X, Y, W, H);
  FHits := FHits + [Hit];
end;

function TMiniSurface.HitAt(LX, LY: Single): Integer;
begin
  for var I := High(FHits) downto 0 do
    with FHits[I].R do
      if (LX >= X) and (LX < X + Width) and (LY >= Y) and (LY < Y + Height) then Exit(FHits[I].Id);
  Result := 0;
end;

function TMiniSurface.HitRectScreen(Id: Integer): TRect;
begin
  var SR := ScreenRect;
  Result := SR;
  for var H in FHits do
    if H.Id = Id then
      Exit(Rect(SR.Left + Round(H.R.X * FScale), SR.Top + Round(H.R.Y * FScale),
        SR.Left + Round((H.R.X + H.R.Width) * FScale), SR.Top + Round((H.R.Y + H.R.Height) * FScale)));
end;

procedure TMiniSurface.Render;
var BI: TBitmapInfo; Bits: Pointer; Sz: TSize; Src: TPoint; Blend: TBlendFunction;
begin
  if (FWnd = 0) or not IsWindow(FWnd) then Exit;
  FHits := nil;
  var W := PxW; var H := PxH;
  FillChar(BI, SizeOf(BI), 0);
  BI.bmiHeader.biSize := SizeOf(BI.bmiHeader);
  BI.bmiHeader.biWidth := W;
  BI.bmiHeader.biHeight := -H;
  BI.bmiHeader.biPlanes := 1;
  BI.bmiHeader.biBitCount := 32;
  BI.bmiHeader.biCompression := BI_RGB;
  var DC := CreateCompatibleDC(0);
  var DIB := CreateDIBSection(DC, BI, DIB_RGB_COLORS, Bits, 0, 0);
  if DIB = 0 then begin DeleteDC(DC); Exit; end;
  var Old := SelectObject(DC, DIB);
  try
    var Bmp := TGPBitmap.Create(W, H, W * 4, PixelFormat32bppPARGB, Bits);
    var G := TGPGraphics.Create(Bmp);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias);
      G.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
      G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      G.ScaleTransform(FScale, FScale);
      Draw(G);
    finally G.Free; Bmp.Free; end;
    GdiFlush;
    Sz.cx := W; Sz.cy := H; Src := Point(0, 0);
    Blend.BlendOp := AC_SRC_OVER; Blend.BlendFlags := 0;
    Blend.SourceConstantAlpha := 255; Blend.AlphaFormat := AC_SRC_ALPHA;
    UpdateLayeredWindow(FWnd, 0, nil, @Sz, DC, @Src, 0, @Blend, ULW_ALPHA);
  finally
    SelectObject(DC, Old); DeleteObject(DIB); DeleteDC(DC);
  end;
end;

procedure TMiniSurface.ShowAt(X, Y: Integer; Activate: Boolean);
begin
  if FWnd = 0 then Exit;
  FHover := 0; FPress := 0;
  Render;
  if Activate then
  begin
    SetWindowPos(FWnd, HWND_TOPMOST, X, Y, 0, 0, SWP_NOSIZE or SWP_SHOWWINDOW);
    SetForegroundWindow(FWnd);
  end
  else SetWindowPos(FWnd, HWND_TOPMOST, X, Y, 0, 0, SWP_NOSIZE or SWP_SHOWWINDOW or SWP_NOACTIVATE);
end;

procedure TMiniSurface.Hide;
begin
  if Visible then
  begin
    ShowWindow(FWnd, SW_HIDE);
    FOwner.Popped(Self);
  end;
end;

procedure TMiniSurface.MouseDown(Id: Integer; LX, LY: Single); begin end;
procedure TMiniSurface.MouseDrag(Id: Integer; LX, LY: Single); begin end;
procedure TMiniSurface.MouseUp(Id: Integer; LX, LY: Single); begin end;
procedure TMiniSurface.Click(Id: Integer); begin end;
procedure TMiniSurface.DoubleClick; begin end;
procedure TMiniSurface.MiddleClick; begin end;
procedure TMiniSurface.RightClick; begin FOwner.DoMenu; end;
procedure TMiniSurface.Wheel(Delta: Integer); begin end;
procedure TMiniSurface.Deactivated(NewActive: HWND); begin end;

procedure TMiniSurface.WndProc(var Msg: TMessage);
  function LX: Single; begin Result := SmallInt(LoWord(Msg.LParam)) / FScale; end;
  function LY: Single; begin Result := SmallInt(HiWord(Msg.LParam)) / FScale; end;
begin
  case Msg.Msg of
    WM_MOUSEMOVE:
      begin
        if not FTracking then
        begin
          var T: TTrackMouseEvent;
          T.cbSize := SizeOf(T); T.dwFlags := TME_LEAVE; T.hwndTrack := FWnd; T.dwHoverTime := 0;
          FTracking := TrackMouseEvent(T);
        end;
        if FPress > 0 then MouseDrag(FPress, LX, LY)
        else
        begin
          var Id := HitAt(LX, LY);
          if Id <> FHover then begin FHover := Id; Render; end;
        end;
        Msg.Result := 0; Exit;
      end;
    WM_MOUSELEAVE:
      begin
        FTracking := False;
        if FHover <> 0 then begin FHover := 0; Render; end;
        Msg.Result := 0; Exit;
      end;
    WM_LBUTTONDOWN:
      begin
        SetCapture(FWnd);
        FPress := HitAt(LX, LY);
        if FPress > 0 then MouseDown(FPress, LX, LY);
        Render;
        Msg.Result := 0; Exit;
      end;
    WM_LBUTTONUP:
      begin
        if GetCapture = FWnd then ReleaseCapture;
        var P := FPress; FPress := 0;
        if P > 0 then
        begin
          MouseUp(P, LX, LY);
          if HitAt(LX, LY) = P then Click(P);
        end;
        if FWnd <> 0 then Render;
        Msg.Result := 0; Exit;
      end;
    WM_LBUTTONDBLCLK: begin DoubleClick; Msg.Result := 0; Exit; end;
    WM_MBUTTONUP: begin MiddleClick; Msg.Result := 0; Exit; end;
    WM_RBUTTONUP: begin RightClick; Msg.Result := 0; Exit; end;
    WM_MOUSEWHEEL: begin Wheel(SmallInt(HiWord(Msg.WParam))); Msg.Result := 0; Exit; end;
    WM_MOUSEACTIVATE:
      if FNoActivate then begin Msg.Result := MA_NOACTIVATE; Exit; end;
    WM_ACTIVATE:
      if LoWord(Msg.WParam) = WA_INACTIVE then Deactivated(HWND(Msg.LParam));
    WM_NCDESTROY:
      begin
        Msg.Result := DefWindowProc(FWnd, Msg.Msg, Msg.WParam, Msg.LParam);
        FWnd := 0; // e.g. Explorer destroyed the taskbar we were parented to
        Exit;
      end;
  end;
  Msg.Result := DefWindowProc(FWnd, Msg.Msg, Msg.WParam, Msg.LParam);
end;

{ ---------- popups ---------- }

constructor TMiniPopup.CreatePopup(ACtl: TTrayController; W, H: Integer);
begin
  inherited CreateNew(nil);
  FCtl := ACtl;
  BorderStyle := bsNone;
  Color := DP_COLOR_SURFACE;
  AlphaBlend := True;       // soft, slightly see-through like system flyouts
  AlphaBlendValue := 236;
  DoubleBuffered := True;
  Font.Name := 'Segoe UI';
  ClientWidth := W;
  ClientHeight := H;
end;

procedure TMiniPopup.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.ExStyle := Params.ExStyle or WS_EX_TOOLWINDOW or WS_EX_TOPMOST or WS_EX_NOACTIVATE;
  Params.WndParent := 0;
  Params.WindowClass.Style := Params.WindowClass.Style or CS_DROPSHADOW;
end;

procedure TMiniPopup.CreateWnd;
const DWMWA_WINDOW_CORNER_PREFERENCE = 33; DWMWCP_ROUND = 2;
begin
  inherited;
  var Pref: Integer := DWMWCP_ROUND; // Windows 11: rounded corners like system flyouts
  DwmSetWindowAttribute(Handle, DWMWA_WINDOW_CORNER_PREFERENCE, @Pref, SizeOf(Pref));
  var NoBorder: Cardinal := $FFFFFFFE; // DWMWA_BORDER_COLOR = none: no outline on Windows 11
  DwmSetWindowAttribute(Handle, 34, @NoBorder, SizeOf(NoBorder));
end;

procedure TMiniPopup.Paint;
begin
  inherited; // no frame line: the soft shadow and rounded corners outline it
end;

function TMiniPopup.NewButton(Kind: TIconKind; X, Y, Size: Integer; Accent: Boolean): TModernVectorButton;
begin
  Result := TModernVectorButton.Create(Self);
  Result.Parent := Self;
  Result.IconKind := Kind;
  Result.IsCircular := Accent; // like the player: only play is round, others rounded-square hover
  Result.IsAccent := Accent;
  Result.SetBounds(X, Y, Size, Size);
  Result.OnClick := ButtonClick;
end;

function TMiniPopup.NewLabel(X, Y, W, H: Integer; Pt: Integer; Bold: Boolean): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := Self;
  Result.AutoSize := False;
  Result.SetBounds(X, Y, W, H);
  Result.ShowAccelChar := False;
  Result.EllipsisPosition := epEndEllipsis;
  Result.Alignment := taCenter;
  Result.Layout := tlCenter;
  Result.Transparent := True;
  Result.Font.Name := 'Segoe UI';
  Result.Font.Size := Pt;
  if Bold then Result.Font.Style := [fsBold];
end;

procedure TMiniPopup.ButtonClick(Sender: TObject); begin end;

procedure TMiniPopup.Apply;
begin
  if Color <> DP_COLOR_SURFACE then begin Color := DP_COLOR_SURFACE; Invalidate; end;
end;

procedure TMiniPopup.ShowNoActivate(X, Y: Integer);
begin
  Apply;
  SetBounds(X, Y, Width, Height);
  ShowWindow(Handle, SW_SHOWNOACTIVATE);
  Visible := True;
  SetWindowPos(Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
end;

procedure TMiniPopup.HidePopup;
begin
  if Visible then
  begin
    Hide;
    FCtl.Popped(Self);
  end;
end;

function TMiniPopup.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  FCtl.SetVolumeTo(FCtl.FNow.Volume + (WheelDelta div 120) * 5);
  Result := True;
end;

{ TMiniPlayerPopup }

procedure TMiniPlayerPopup.Apply;
begin
  inherited;
  var N := FCtl.FNow;
  if FPlay <> nil then
    if N.State = 1 then FPlay.IconKind := ikPause else FPlay.IconKind := ikPlay;
  if FVolBtn <> nil then
    if N.Muted or (N.Volume = 0) then FVolBtn.IconKind := ikMute else FVolBtn.IconKind := ikVolume;
  if FSeek <> nil then
  begin
    FSeek.Enabled := N.CanSeek;
    FSeek.TotalTimeMs := N.DurationMS;
    if not FSeek.IsDragging then
      if N.DurationMS > 0 then FSeek.Position := EnsureRange(N.PositionMS / N.DurationMS, 0, 1) else FSeek.Position := 0;
  end;
  if FPos <> nil then begin FPos.Font.Color := DP_COLOR_MUTED; FPos.Caption := TrayTimeText(N.PositionMS); end;
  if FDur <> nil then begin FDur.Font.Color := DP_COLOR_MUTED; FDur.Caption := TrayTimeText(N.DurationMS); end;
  if FTitle <> nil then
  begin
    FTitle.Font.Color := DP_COLOR_TEXT;
    if N.Title <> '' then FTitle.Caption := N.Title else FTitle.Caption := 'VLC Modern';
  end;
  if FArtist <> nil then begin FArtist.Font.Color := DP_COLOR_MUTED; FArtist.Caption := N.Artist; end;
  if FArtBox <> nil then FArtBox.Invalidate;
end;

procedure TMiniPlayerPopup.SeekTo(Sender: TObject; NewPosition: Single);
begin
  if Assigned(FCtl.FCallbacks.Seek) and (FCtl.FNow.DurationMS > 0) then
  begin
    FCtl.FNow.PositionMS := Round(NewPosition * FCtl.FNow.DurationMS);
    FCtl.FCallbacks.Seek(FCtl.FNow.PositionMS);
  end;
end;

procedure TMiniPlayerPopup.ArtPaint(Sender: TObject);
begin
  var B := TPaintBox(Sender);
  B.Canvas.Brush.Color := Color;
  B.Canvas.FillRect(B.ClientRect);
  var G := TGPGraphics.Create(B.Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias);
    G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    var T := DP_COLOR_TEXT;
    DrawArt(G, FCtl.FArt, 0, 0, B.Width, B.Height, MulDiv(10, CurrentPPI, 96), ARGB(DP_COLOR_MUTED),
      MakeColor(22, GetRValue(T), GetGValue(T), GetBValue(T)));
  finally G.Free; end;
end;

procedure TMiniPlayerPopup.ArtClick(Sender: TObject);
begin
  FCtl.HideAll;
  if Assigned(FCtl.FCallbacks.Restore) then FCtl.FCallbacks.Restore();
end;

procedure TMiniPlayerPopup.ButtonClick(Sender: TObject);
begin
  with FCtl.FCallbacks do
    if Sender = FPrev then begin if Assigned(Previous) then Previous(); end
    else if Sender = FNext then begin if Assigned(Next) then Next(); end
    else if Sender = FPlay then
    begin
      if Assigned(PlayPause) then PlayPause();
      if FCtl.FNow.State = 1 then FCtl.FNow.State := 2 else FCtl.FNow.State := 1; // instant feedback
      Apply;
    end
    else if Sender = FVolBtn then FCtl.ShowVolume(Self);
end;

constructor TMiniBar.CreateBar(ACtl: TTrayController);
begin
  CreatePopup(ACtl, 392, 48);
  FPrev := NewButton(ikPrev, 8, 8, 32, False);
  FPlay := NewButton(ikPlay, 44, 6, 36, True);
  FNext := NewButton(ikNext, 84, 8, 32, False);
  FPos := NewLabel(118, 14, 46, 20, 9, False);
  FSeek := TModernSeekBar.Create(Self);
  FSeek.Parent := Self;
  FSeek.SetBounds(166, 12, 180, 24);
  FSeek.OnSeek := SeekTo;
  FVolBtn := NewButton(ikVolume, 352, 8, 32, False);
  if Screen.PixelsPerInch <> 96 then ScaleBy(Screen.PixelsPerInch, 96);
end;

constructor TMiniArtTile.CreateTile(ACtl: TTrayController);
begin
  CreatePopup(ACtl, 48, 48);
  FArtBox := TPaintBox.Create(Self);
  FArtBox.Parent := Self;
  FArtBox.SetBounds(4, 4, 40, 40);
  FArtBox.OnPaint := ArtPaint;
  FArtBox.OnClick := ArtClick;
  FArtBox.Cursor := crHandPoint;
  FArtBox.Hint := Translate('Open player'); FArtBox.ShowHint := True;
  if Screen.PixelsPerInch <> 96 then ScaleBy(Screen.PixelsPerInch, 96);
end;

constructor TMiniFlyout.CreateFlyout(ACtl: TTrayController);
begin
  CreatePopup(ACtl, 420, 112);
  FArtBox := TPaintBox.Create(Self);
  FArtBox.Parent := Self;
  FArtBox.SetBounds(14, 10, 58, 58);
  FArtBox.OnPaint := ArtPaint;
  FArtBox.OnClick := ArtClick;
  FArtBox.Cursor := crHandPoint;
  FArtBox.Hint := Translate('Open player'); FArtBox.ShowHint := True;
  FTitle := NewLabel(96, 12, 152, 26, 11, True);
  FArtist := NewLabel(96, 38, 152, 22, 9, False);
  FPrev := NewButton(ikPrev, 252, 22, 34, False);
  FPlay := NewButton(ikPlay, 290, 17, 44, True);
  FNext := NewButton(ikNext, 338, 22, 34, False);
  FVolBtn := NewButton(ikVolume, 378, 22, 34, False);
  FPos := NewLabel(6, 80, 52, 20, 8, False);
  FSeek := TModernSeekBar.Create(Self);
  FSeek.Parent := Self;
  FSeek.SetBounds(60, 78, 300, 24);
  FSeek.OnSeek := SeekTo;
  FDur := NewLabel(362, 80, 52, 20, 8, False);
  if Screen.PixelsPerInch <> 96 then ScaleBy(Screen.PixelsPerInch, 96);
end;

{ TMiniVolume }

constructor TMiniVolume.CreateVolume(ACtl: TTrayController);
begin
  CreatePopup(ACtl, 56, 210);
  FPct := NewLabel(2, 6, 52, 20, 9, True);
  FSlider := TModernVolumeSlider.Create(Self);
  FSlider.Parent := Self;
  FSlider.Vertical := True;
  FSlider.SetBounds(10, 28, 36, 138);
  FSlider.OnVolumeChange := VolumeTo;
  FMute := NewButton(ikVolume, 12, 170, 32, False);
  if Screen.PixelsPerInch <> 96 then ScaleBy(Screen.PixelsPerInch, 96);
end;

procedure TMiniVolume.Apply;
begin
  inherited;
  if not FSlider.IsDragging then FSlider.Volume := FCtl.FNow.Volume;
  // Same colours as the player's volume readout: red above 100 %.
  if FCtl.FNow.Volume > 100 then FPct.Font.Color := RGB($E7, $4C, $3C) else FPct.Font.Color := DP_COLOR_MUTED;
  if FCtl.FNow.Muted then FPct.Caption := Translate('Mute') else FPct.Caption := IntToStr(FCtl.FNow.Volume) + '%';
  if FCtl.FNow.Muted or (FCtl.FNow.Volume = 0) then FMute.IconKind := ikMute else FMute.IconKind := ikVolume;
  FSlider.Invalidate;
end;

procedure TMiniVolume.VolumeTo(Sender: TObject; Volume: Integer);
begin
  FCtl.SetVolumeTo(Volume);
end;

procedure TMiniVolume.ButtonClick(Sender: TObject);
begin
  if Sender = FMute then
  begin
    FCtl.FNow.Muted := not FCtl.FNow.Muted;
    if Assigned(FCtl.FCallbacks.ToggleMute) then FCtl.FCallbacks.ToggleMute();
    Apply;
    if Anchor <> nil then Anchor.Apply;
  end;
end;

{ ---------- TTaskbarWidget (mode 2, inside the taskbar) ---------- }

function TTaskbarWidget.PushLevel(V: Single): Boolean;
// FluentFlyout-style: every bar has its own target each step (the level spread over
// a bass-heavy curve with per-bar jitter); bars jump up at once and fall at 0.8.
const Curve: array[0..15] of Single = (0.55, 0.8, 1.0, 0.9, 0.75, 0.95, 0.85, 0.7, 1.0, 0.8, 0.65, 0.9, 0.75, 0.6, 0.7, 0.45);
begin
  Inc(FStep);
  V := EnsureRange(V, 0, 1);
  Result := False;
  for var I := 0 to High(FLevels) do
  begin
    // cheap hash noise, new value every 2 steps per bar
    var Hh := Cardinal((FStep div 2) * 73856093) xor Cardinal(I * 19349663);
    Hh := (Hh xor (Hh shr 13)) * 1274126177;
    var Rnd := ((Hh shr 8) and $FFFF) / 65535;
    var Target := V * Curve[I] * (0.25 + 0.75 * Rnd);
    if Target > FLevels[I] then FLevels[I] := Target
    else FLevels[I] := FLevels[I] * 0.72 + Target * 0.28;
    if FLevels[I] < 0.003 then FLevels[I] := 0 else Result := True;
  end;
end;

procedure TTaskbarWidget.Draw(G: TGPGraphics);
begin
  var N := FOwner.FNow;
  // No frame: text and bars sit on the taskbar itself; the text colour follows the
  // taskbar (light/dark), the bars keep the player's accent. Hover = native-like tint.
  var Text, Sub: Cardinal;
  if FLight then begin Text := MakeColor(255, 26, 26, 26); Sub := MakeColor(255, 96, 96, 96); end
  else begin Text := MakeColor(255, 245, 245, 245); Sub := MakeColor(255, 178, 178, 178); end;
  var Plate := MakeColor(1, 0, 0, 0); // alpha 1: the whole area still takes the mouse
  if FHover = HIT_BODY then
    if FLight then Plate := MakeColor(16, 0, 0, 0) else Plate := MakeColor(20, 255, 255, 255);
  FillRound(G, 1, 3, FW - 2, FH - 6, 8, Plate);
  AddHit(HIT_BODY, 0, 0, FW, FH);
  var CY := FH / 2;
  var AS_ := Min(FH - 10, 30.0);
  var Glass: Cardinal; if FLight then Glass := MakeColor(22, 0, 0, 0) else Glass := MakeColor(30, 255, 255, 255);
  DrawArt(G, FOwner.FArt, 6, CY - AS_ / 2, AS_, AS_, 6, Text, Glass);
  var TX := 6 + AS_ + 8;
  var Title := N.Title; if Title = '' then Title := 'VLC Modern';
  if N.Artist <> '' then
  begin
    DrawText(G, Title, TX, CY - 16, 96, 17, 12, True, Text);
    DrawText(G, N.Artist, TX, CY + 1, 96, 16, 11, False, Sub);
  end
  else DrawText(G, Title, TX, CY - 10, 96, 20, 12, True, Text);
  // Level bars: the cover's colour, lifted for contrast on the taskbar; no cover =
  // neutral grey (light on a dark taskbar, dark on a light one). No blue by default.
  var BX := TX + 100;
  // Thin bars mirrored around the centre line (they grow up and down), light on a
  // dark taskbar / dark on a light one, with just a hint of the cover's colour.
  var MaxH := FH - 10.0;
  var BarCol: Cardinal;
  var Base: TColor;
  if FLight then Base := RGB(32, 32, 32) else Base := RGB(240, 240, 240);
  if FOwner.FArt <> nil then Base := MixColor(Base, FOwner.FArtTint, 0.18);
  BarCol := ARGB(Base);
  var B := TGPSolidBrush.Create(BarCol);
  try
    for var I := 0 to High(FLevels) do
    begin
      var H := Max(3.0, FLevels[I] * MaxH);
      var P := RoundPath(BX + I * 5.0, CY - H / 2, 2.6, H, 1.3);
      try G.FillPath(B, P); finally P.Free; end;
    end;
  finally B.Free; end;
end;

procedure TTaskbarWidget.Click(Id: Integer);
begin
  FOwner.ToggleFlyout;
end;

procedure TTaskbarWidget.DoubleClick;
begin
  FOwner.HideAll;
  if Assigned(FOwner.FCallbacks.Restore) then FOwner.FCallbacks.Restore();
end;

procedure TTaskbarWidget.MiddleClick;
begin
  if Assigned(FOwner.FCallbacks.Next) then FOwner.FCallbacks.Next();
end;

procedure TTaskbarWidget.RightClick;
begin
  FOwner.HideAll;
  FOwner.DoMenu;
end;

procedure TTaskbarWidget.Wheel(Delta: Integer);
begin
  var V := EnsureRange(FOwner.FNow.Volume + (Delta div 120) * 5, 0, 100);
  FOwner.FNow.Volume := V;
  if Assigned(FOwner.FCallbacks.SetVolume) then FOwner.FCallbacks.SetVolume(V);
end;

{ ---------- icons ---------- }

function MakeStateIcon(Size: Integer; Playing: Boolean): HICON;
var Bmp: TBitmap; G: TGPGraphics; Info: TIconInfo; Mask: HBITMAP;
begin
  Bmp := TBitmap.Create;
  try
    Bmp.PixelFormat := pf32bit; Bmp.AlphaFormat := afDefined;
    Bmp.SetSize(Size, Size);
    FillChar(Bmp.ScanLine[Size - 1]^, Size * Size * 4, 0);
    G := TGPGraphics.Create(Bmp.Canvas.Handle);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias);
      FillCircle(G, Size / 2, Size / 2, Size / 2 - 0.5, ARGB(DP_COLOR_ACCENT));
      if Playing then DrawDockIcon(G, ikPause, Size / 2, Size / 2, Size * 0.85, 1.0, MakeColor(255, 24, 24, 24))
      else DrawDockIcon(G, ikPlay, Size / 2, Size / 2, Size * 0.85, 1.0, MakeColor(255, 24, 24, 24));
    finally G.Free; end;
    Mask := CreateBitmap(Size, Size, 1, 1, nil);
    try
      Info.fIcon := True; Info.xHotspot := 0; Info.yHotspot := 0;
      Info.hbmMask := Mask; Info.hbmColor := Bmp.Handle;
      Result := CreateIconIndirect(Info);
    finally DeleteObject(Mask); end;
  finally Bmp.Free; end;
end;

{ ---------- TTrayController ---------- }

constructor TTrayController.Create(const Callbacks: TTrayCallbacks; Mode: Integer);
begin
  inherited Create;
  FCallbacks := Callbacks;
  FArtTint := DP_COLOR_ACCENT;
  FWnd := AllocateHWnd(WndProc);
  FTaskbarCreated := RegisterWindowMessage('TaskbarCreated');
  var Size := Max(16, GetSystemMetrics(SM_CXSMICON));
  FIcons[0] := MakeStateIcon(Size, False);
  FIcons[1] := MakeStateIcon(Size, True);
  FPreview := GetEnvironmentVariable('VLCM_TASKBAR_PREVIEW') = '1'; // QA: host the widget off-taskbar
  FMode := Mode;
  if (FMode = 2) and not TaskbarWidgetSupported then FMode := 1;
  if FMode = 2 then
  begin
    PlaceWidget;
    if (FWidget = nil) or (FWidget.Handle = 0) then FMode := 1
    else SetTimer(FWnd, TIMER_PLACE, 1000, nil);
  end;
  AddIcon; // both modes: the notification-area icon is always the way back to the player
end;

destructor TTrayController.Destroy;
begin
  KillTimer(FWnd, TIMER_ANIM); KillTimer(FWnd, TIMER_PLACE); KillTimer(FWnd, TIMER_OUTSIDE); KillTimer(FWnd, TIMER_CLICK);
  FreeAndNil(FVol); FreeAndNil(FBar); FreeAndNil(FTile); FreeAndNil(FFly); FreeAndNil(FWidget);
  RemoveIcon;
  for var H in FIcons do if H <> 0 then DestroyIcon(H);
  FreeAndNil(FArt);
  DeallocateHWnd(FWnd);
  inherited;
end;

function TTrayController.InTaskbar: Boolean;
begin
  Result := (FMode = 2) and (FWidget <> nil) and FWidget.Visible;
end;

procedure TTrayController.AddIcon;
begin
  FillChar(FData, SizeOf(FData), 0);
  FData.cbSize := SizeOf(FData);
  FData.Wnd := FWnd;
  FData.uID := TRAY_ID;
  FData.uFlags := NIF_MESSAGE or NIF_ICON or NIF_TIP;
  FData.uCallbackMessage := WM_TRAYCALLBACK;
  FData.hIcon := FIcons[FShownIcon];
  StrPLCopy(FData.szTip, 'VLC Modern', Length(FData.szTip) - 1);
  FAdded := Shell_NotifyIcon(NIM_ADD, @FData);
  if FAdded then
  begin
    FData.uTimeout := NOTIFYICON_VERSION_4; // union with uVersion
    Shell_NotifyIcon(NIM_SETVERSION, @FData);
  end;
end;

procedure TTrayController.RemoveIcon;
begin
  if FAdded then Shell_NotifyIcon(NIM_DELETE, @FData);
  FAdded := False;
end;

procedure TTrayController.SetIcon(Index: Integer);
begin
  if (Index = FShownIcon) or not FAdded then Exit;
  FShownIcon := Index;
  FData.uFlags := NIF_ICON;
  FData.hIcon := FIcons[Index];
  Shell_NotifyIcon(NIM_MODIFY, @FData);
end;

function TTrayController.IconRect: TRect;
var Id: TNotifyIconIdentifier;
begin
  FillChar(Id, SizeOf(Id), 0);
  Id.cbSize := SizeOf(Id); Id.hWnd := FWnd; Id.uID := TRAY_ID;
  try
    if Succeeded(Shell_NotifyIconGetRect(Id, Result)) then Exit;
  except
  end;
  var P := Mouse.CursorPos;
  Result := Rect(P.X - 8, P.Y - 8, P.X + 8, P.Y + 8);
end;

procedure TTrayController.LoadArt(const Path: string);
begin
  if Path = FArtPath then Exit;
  if Path <> FArtTried then begin FArtTried := Path; FArtFails := 0; end;
  FArtPath := Path;
  FreeAndNil(FArt);
  FArtTint := DP_COLOR_ACCENT;
  if (Path = '') or not FileExists(Path) then Exit;
  try
    // Decode once into a small private bitmap (the file stays unlocked).
    // Decode from memory: no file lock, and no GDI+ trouble with '..' or odd paths.
    var MS := TMemoryStream.Create;
    var Src: TGPBitmap := nil;
    try
      var FS := TFileStream.Create(ExpandFileName(Path), fmOpenRead or fmShareDenyNone); // LibVLC keeps its art file open
      try MS.CopyFrom(FS, 0); finally FS.Free; end;
      MS.Position := 0;
      Src := TGPBitmap.Create(TStreamAdapter.Create(MS, soReference) as IStream);
      if Src.GetLastStatus <> Ok then Exit;
      FArt := TGPBitmap.Create(128, 128, PixelFormat32bppPARGB);
      var G := TGPGraphics.Create(FArt);
      try
        G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
        var IW := Src.GetWidth; var IH := Src.GetHeight;
        var Sc := Max(128 / IW, 128 / IH);
        G.DrawImage(Src, MakeRect((128 - IW * Sc) / 2, (128 - IH * Sc) / 2, IW * Sc, IH * Sc));
      finally G.Free; end;
      // Average colour (8x8 grid) tints the bar / flyout like the cover.
      var R, Gr, B, Cnt: Integer; R := 0; Gr := 0; B := 0; Cnt := 0;
      for var Y := 0 to 7 do
        for var X := 0 to 7 do
        begin
          var C: TGPColor;
          FArt.GetPixel(X * 16 + 8, Y * 16 + 8, C);
          Inc(R, (C shr 16) and $FF); Inc(Gr, (C shr 8) and $FF); Inc(B, C and $FF); Inc(Cnt);
        end;
      if Cnt > 0 then FArtTint := RGB(R div Cnt, Gr div Cnt, B div Cnt);
    finally Src.Free; MS.Free; end;
  except
    on E: Exception do
    begin
      FreeAndNil(FArt);
      // LibVLC may still be writing its extracted cover: try again on a later update.
      Inc(FArtFails);
      if FArtFails < 30 then FArtPath := '';
    end;
  end;
end;

function TaskbarIsLight: Boolean;
begin
  Result := False;
  var Reg := TRegistry.Create(KEY_READ);
  try
    Reg.RootKey := HKEY_CURRENT_USER;
    if Reg.OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') and
      Reg.ValueExists('SystemUsesLightTheme') then
      Result := Reg.ReadInteger('SystemUsesLightTheme') = 1;
  except
  end;
  Reg.Free;
end;

type
  TBandScan = record
    Own: HWND;
    MinLeft, MidX, MaxW: Integer;
  end;
  PBandScan = ^TBandScan;

function ScanBand(Wnd: HWND; Data: LPARAM): BOOL; stdcall;
// Third-party bands (network meters, toolbars) living in the right half of the
// taskbar: the widget goes to their left instead of covering them.
var Cls: array[0..63] of Char; R: TRect;
begin
  Result := True;
  var Scan := PBandScan(Data);
  if (Wnd = Scan.Own) or not IsWindowVisible(Wnd) or not GetWindowRect(Wnd, R) then Exit;
  GetClassName(Wnd, Cls, Length(Cls));
  var C := string(Cls);
  if (C = 'ReBarWindow32') or (C = 'MSTaskSwWClass') or (C = 'MSTaskListWClass') or
     (C = 'VLCModernMiniSurface') then Exit;
  if (R.Left > Scan.MidX) and (R.Width > 0) and (R.Width < Scan.MaxW) and (R.Left < Scan.MinLeft) then
    Scan.MinLeft := R.Left;
end;

procedure TTrayController.PlaceWidget;
// Child of Shell_TrayWnd, just left of the notification area, vertically centred.
// Hidden (and the icon used instead) when the taskbar is vertical or missing.
begin
  var Taskbar := FindWindow('Shell_TrayWnd', nil);
  if (Taskbar = 0) and not FPreview then
  begin
    if (FWidget <> nil) and FWidget.Visible then ShowWindow(FWidget.Handle, SW_HIDE);
    Exit;
  end;
  if (FWidget <> nil) and ((FWidget.Handle = 0) or (GetParent(FWidget.Handle) <> Taskbar)) then
    FreeAndNil(FWidget); // Explorer restarted
  var TB, TR: TRect;
  if Taskbar <> 0 then GetWindowRect(Taskbar, TB)
  else TB := Rect(Screen.WorkAreaRect.Left, Screen.WorkAreaRect.Bottom - 48, Screen.WorkAreaRect.Right, Screen.WorkAreaRect.Bottom);
  if TB.Width <= TB.Height then
  begin
    if FWidget <> nil then ShowWindow(FWidget.Handle, SW_HIDE);
    Exit;
  end;
  if FWidget = nil then
  begin
    if Taskbar <> 0 then
      FWidget := TTaskbarWidget.Create(Self, 0, WS_CHILD or WS_CLIPSIBLINGS, Taskbar, True)
    else
      FWidget := TTaskbarWidget.Create(Self, WS_EX_TOOLWINDOW or WS_EX_TOPMOST, WS_POPUP, 0, True);
    FWidget.FW := 232;
    FWidget.FLight := TaskbarIsLight;
    FPlaceTicks := 0;
  end;
  if FWidget.Handle = 0 then Exit;
  if not FNow.ShowWidget or (FNow.State = 0) then
  begin
    // Video on screen or nothing loaded: stay out of the taskbar (the icon remains).
    if FWidget.Visible then
    begin
      if (FFly <> nil) and FFly.Visible then HideAll;
      ShowWindow(FWidget.Handle, SW_HIDE);
    end;
    Exit;
  end;
  var Scale := FWidget.FScale;
  var NewH := EnsureRange(TB.Height / Scale - 4, 30, 46);
  var Resized := Abs(NewH - FWidget.FH) > 0.5;
  FWidget.FH := NewH;
  Inc(FPlaceTicks);
  if FPlaceTicks mod 5 = 0 then
  begin
    var L := TaskbarIsLight;
    if L <> FWidget.FLight then begin FWidget.FLight := L; Resized := True; end;
  end;
  var Tray := 0; if Taskbar <> 0 then Tray := FindWindowEx(Taskbar, 0, 'TrayNotifyWnd', nil);
  if (Tray <> 0) and GetWindowRect(Tray, TR) and (TR.Left > TB.Left + TB.Width div 2) then
  else TR.Left := TB.Right - Round(260 * Scale);
  if Taskbar <> 0 then
  begin
    var Scan: TBandScan;
    Scan.Own := FWidget.Handle; Scan.MinLeft := TR.Left;
    Scan.MidX := TB.Left + TB.Width div 2; Scan.MaxW := TB.Width div 3;
    EnumChildWindows(Taskbar, @ScanBand, LPARAM(@Scan));
    TR.Left := Scan.MinLeft;
  end;
  var X := TR.Left - FWidget.PxW - Round(8 * Scale);
  var Y := (TB.Height - FWidget.PxH) div 2;
  if Taskbar = 0 then begin X := X; Y := TB.Top + Y; end else X := X - TB.Left;
  if Resized or not FWidget.Visible then FWidget.Render;
  var Cur: TRect; GetWindowRect(FWidget.Handle, Cur);
  if Taskbar <> 0 then MapWindowPoints(0, Taskbar, Cur, 2);
  if (Cur.Left <> X) or (Cur.Top <> Y) or not FWidget.Visible then
    SetWindowPos(FWidget.Handle, HWND_TOP, X, Y, 0, 0, SWP_NOSIZE or SWP_NOACTIVATE or SWP_SHOWWINDOW);
end;

procedure TTrayController.UpdateAnim;
begin
  var Want := (FWidget <> nil) and FWidget.Visible and (FNow.State = 1);
  if Want and not FAnimOn then
  begin
    SetTimer(FWnd, TIMER_ANIM, 60, nil); // ~16 samples/s: smooth enough, tiny CPU
    FAnimOn := True;
  end;
end;

function PlaceAboveRect(W, H: Integer; const Anchor: TRect; Scale: Single): TPoint;
begin
  var Work := Screen.MonitorFromRect(Anchor).WorkareaRect;
  var Gap := Round(8 * Scale);
  var L := (Anchor.Left + Anchor.Right) div 2 - W div 2;
  var T: Integer;
  if Anchor.Top >= Work.Bottom - 4 then T := Work.Bottom - H - Gap
  else if Anchor.Bottom <= Work.Top + 4 then T := Work.Top + Gap
  else T := Anchor.Top - H - Gap;
  if Anchor.Left >= Work.Right - 4 then L := Work.Right - W - Gap;
  if Anchor.Right <= Work.Left + 4 then L := Work.Left + Gap;
  L := EnsureRange(L, Work.Left + Gap, Work.Right - W - Gap);
  if T < Work.Top + Gap then T := Work.Top + Gap;
  Result := Point(L, T);
end;

procedure TTrayController.HideAll;
begin
  if FVol <> nil then FVol.HidePopup;
  if FBar <> nil then FBar.HidePopup;
  if FTile <> nil then FTile.HidePopup;
  if FFly <> nil then FFly.HidePopup;
end;

procedure TTrayController.ToggleBar;
begin
  if (FBar <> nil) and FBar.Visible then begin HideAll; Exit; end;
  if FBar = nil then
  begin
    FBar := TMiniBar.CreateBar(Self);
    FTile := TMiniArtTile.CreateTile(Self);
  end;
  // Bar + art tile side by side, centred over the icon.
  var Scale := Screen.PixelsPerInch / 96;
  var Gap := Round(6 * Scale);
  var Total := FBar.Width + Gap + FTile.Width;
  var P := PlaceAboveRect(Total, FBar.Height, IconRect, Scale);
  FBar.ShowNoActivate(P.X, P.Y);
  FTile.ShowNoActivate(P.X + FBar.Width + Gap, P.Y);
  WatchOutside;
end;

procedure TTrayController.ToggleFlyout;
begin
  if (FFly <> nil) and FFly.Visible then begin HideAll; Exit; end;
  if FFly = nil then FFly := TMiniFlyout.CreateFlyout(Self);
  var P := PlaceAboveRect(FFly.Width, FFly.Height, FWidget.ScreenRect, Screen.PixelsPerInch / 96);
  FFly.ShowNoActivate(P.X, P.Y);
  WatchOutside;
end;

procedure TTrayController.ShowVolume(Anchor: TMiniPlayerPopup);
begin
  if (FVol <> nil) and FVol.Visible then begin FVol.HidePopup; Exit; end;
  if FVol = nil then FVol := TMiniVolume.CreateVolume(Self);
  FVol.Anchor := Anchor;
  var B := Anchor.FVolBtn.BoundsRect;
  var C := Anchor.ClientToScreen(Point((B.Left + B.Right) div 2, B.Top));
  var Gap := MulDiv(6, Screen.PixelsPerInch, 96);
  var Work := Screen.MonitorFromRect(Anchor.BoundsRect).WorkareaRect;
  var Y := Anchor.Top - FVol.Height - Gap;
  if Y < Work.Top then Y := Anchor.Top + Anchor.Height + Gap; // taskbar at the top: open below
  var X := EnsureRange(C.X - FVol.Width div 2, Work.Left, Work.Right - FVol.Width);
  FVol.ShowNoActivate(X, Y);
  WatchOutside;
end;

procedure TTrayController.SetVolumeTo(V: Integer);
begin
  V := EnsureRange(V, 0, 200); // same range as the player's volume slider
  FNow.Volume := V;
  FNow.Muted := False;
  if Assigned(FCallbacks.SetVolume) then FCallbacks.SetVolume(V);
  if (FVol <> nil) and FVol.Visible then FVol.Apply;
  if (FBar <> nil) and FBar.Visible then FBar.Apply;
  if (FFly <> nil) and FFly.Visible then FFly.Apply;
end;

procedure TTrayController.Popped(S: TObject);
begin
  FLastHide := GetTickCount;
  if (S <> FVol) and (FVol <> nil) and FVol.Visible and (FVol.Anchor = S) then FVol.HidePopup;
end;

procedure TTrayController.WatchOutside;
begin
  FWasDown := True; // ignore the press that opened the popup
  GetAsyncKeyState(VK_LBUTTON); GetAsyncKeyState(VK_RBUTTON); GetAsyncKeyState(VK_MBUTTON); // reset bit 0
  SetTimer(FWnd, TIMER_OUTSIDE, 50, nil);
end;

procedure TTrayController.CheckOutside;
// A press anywhere outside the mini player's windows closes its popups (they never
// take focus, so WM_ACTIVATE can't be used: the taskbar keeps it).
  function Inside(F: TForm; const P: TPoint): Boolean;
  begin
    Result := (F <> nil) and F.Visible and PtInRect(F.BoundsRect, P);
  end;
begin
  var AnyOpen := ((FBar <> nil) and FBar.Visible) or ((FFly <> nil) and FFly.Visible) or ((FVol <> nil) and FVol.Visible);
  if not AnyOpen then begin KillTimer(FWnd, TIMER_OUTSIDE); Exit; end;
  // Bit 15 = held now; bit 0 = pressed since the last poll (catches very short clicks).
  var L := GetAsyncKeyState(VK_LBUTTON); var R := GetAsyncKeyState(VK_RBUTTON); var M := GetAsyncKeyState(VK_MBUTTON);
  var Down := (L < 0) or (R < 0) or (M < 0);
  var Tapped := ((L and 1) <> 0) or ((R and 1) <> 0) or ((M and 1) <> 0);
  if (Down and not FWasDown) or (Tapped and not Down) then
  begin
    var P := Mouse.CursorPos;
    if (FVol <> nil) and FVol.Visible and not Inside(FVol, P) and
       not ((FVol.Anchor <> nil) and PtInRect(FVol.Anchor.FVolBtn.BoundsRect, FVol.Anchor.ScreenToClient(P))) then
      FVol.HidePopup;
    var Ours := Inside(FBar, P) or Inside(FTile, P) or Inside(FFly, P) or Inside(FVol, P) or
      ((FWidget <> nil) and FWidget.Visible and PtInRect(FWidget.ScreenRect, P)) or
      (FAdded and PtInRect(IconRect, P));
    if not Ours then HideAll;
  end;
  FWasDown := Down;
end;

procedure TTrayController.DoMenu;
begin
  SetForegroundWindow(FWnd);
  if Assigned(FCallbacks.Menu) then FCallbacks.Menu(Mouse.CursorPos);
end;

procedure TTrayController.Update(const Now: TTrayNowPlaying);
begin
  var Changed := (Now.Title <> FNow.Title) or (Now.Artist <> FNow.Artist) or
    (Now.ArtworkPath <> FArtPath) or (Now.State <> FNow.State);
  var WasShown := FNow.ShowWidget;
  FNow := Now;
  LoadArt(Now.ArtworkPath);
  if (FMode = 2) and (Now.ShowWidget <> WasShown) then PlaceWidget; // react at once, not on the next 1 s tick
  if FAdded then
  begin
    if Now.State = 1 then SetIcon(1) else SetIcon(0);
    var Tip := 'VLC Modern';
    if Now.Title <> '' then
    begin
      Tip := Now.Title;
      if Now.Artist <> '' then Tip := Tip + ' - ' + Now.Artist;
    end;
    Tip := Copy(Tip, 1, Length(FData.szTip) - 1);
    if Tip <> string(FData.szTip) then
    begin
      FData.uFlags := NIF_TIP;
      StrPLCopy(FData.szTip, Tip, Length(FData.szTip) - 1);
      Shell_NotifyIcon(NIM_MODIFY, @FData);
    end;
  end;
  if (FWidget <> nil) and FWidget.Visible and Changed and not FAnimOn then FWidget.Render;
  UpdateAnim;
  if (FBar <> nil) and FBar.Visible then begin FBar.Apply; FTile.Apply; end;
  if (FFly <> nil) and FFly.Visible then FFly.Apply;
  if (FVol <> nil) and FVol.Visible then FVol.Apply;
end;

procedure TTrayController.WndProc(var Msg: TMessage);
begin
  if Msg.Msg = WM_TRAYCALLBACK then
  begin
    // Version 4: LOWORD(lParam) = event.
    case LoWord(Msg.LParam) of
      WM_LBUTTONUP, NIN_SELECT: SetTimer(FWnd, TIMER_CLICK, GetDoubleClickTime, nil);
      WM_LBUTTONDBLCLK:
        begin
          KillTimer(FWnd, TIMER_CLICK);
          HideAll;
          if Assigned(FCallbacks.Restore) then FCallbacks.Restore();
        end;
      WM_MBUTTONUP:
        if Assigned(FCallbacks.Next) then FCallbacks.Next();
      WM_CONTEXTMENU, WM_RBUTTONUP:
        begin
          HideAll;
          DoMenu;
        end;
    end;
    Msg.Result := 0;
  end
  else if Msg.Msg = WM_TIMER then
  begin
    case Msg.WParam of
      TIMER_CLICK:
        begin
          KillTimer(FWnd, TIMER_CLICK);
          if FMode = 1 then ToggleBar
          else if InTaskbar then ToggleFlyout
          else begin HideAll; if Assigned(FCallbacks.Restore) then FCallbacks.Restore(); end;
        end;
      TIMER_PLACE: PlaceWidget;
      TIMER_OUTSIDE: CheckOutside;
      TIMER_ANIM:
        begin
          var V: Single := 0;
          if (FNow.State = 1) and not FNow.Muted then
            if Assigned(FCallbacks.Level) and (FSilent < 40) then
            begin
              try V := FCallbacks.Level(); except V := 0; end;
              // Peak is linear and small for music: map -42..0 dB to 0..1, like a meter.
              if V > 0.0001 then begin V := EnsureRange((20 * Log10(V) + 42) / 42, 0, 1); FSilent := 0; end
              else begin V := 0; Inc(FSilent); end; // no meter data at all -> fall back below
            end
            else
            begin
              // Light mode: no audio metering, a calm pseudo-random motion.
              FSimT := FSimT + 0.06;
              V := 0.7 + 0.3 * Abs(Sin(FSimT * 3.1) * Sin(FSimT * 1.3));
            end;
          var Active := (FWidget <> nil) and FWidget.PushLevel(V);
          if (FWidget <> nil) and FWidget.Visible then FWidget.Render;
          if not Active and (FNow.State <> 1) then
          begin
            KillTimer(FWnd, TIMER_ANIM); // bars have settled: no more work while paused
            FAnimOn := False;
          end;
        end;
    end;
    Msg.Result := 0;
  end
  else if (FTaskbarCreated <> 0) and (Msg.Msg = FTaskbarCreated) then
  begin
    // Explorer restarted: re-add the icon (both modes) and rebuild the widget.
    FAdded := False; AddIcon;
    if FMode = 2 then begin FreeAndNil(FWidget); PlaceWidget; end;
    Msg.Result := 0;
  end
  else Msg.Result := DefWindowProc(FWnd, Msg.Msg, Msg.WParam, Msg.LParam);
end;

end.
