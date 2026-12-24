unit CurvedControls;

interface

uses
  DockThemes, Winapi.Windows, Winapi.Messages, System.Classes, System.Types, System.SysUtils,
  System.UITypes, Vcl.Controls, Vcl.Graphics, Vcl.Forms, Vcl.StdCtrls, Vcl.Menus, Vcl.ExtCtrls,
  Winapi.GDIPAPI, Winapi.GDIPOBJ, System.Math, IconSets;

type
  TPlayerProgress = class(TCustomControl)
  private
    FPosition, FMax: Integer;
    procedure SetPosition(Value: Integer);
    procedure SetMax(Value: Integer);
  protected
    // A width change repaints everything; old pixels stayed on screen otherwise.
    procedure Resize; override;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
  published
    property Max: Integer read FMax write SetMax default 100;
    property Position: Integer read FPosition write SetPosition default 0;
    property TabOrder;
  end;

  TPlayerSliderOrientation = (psoHorizontal, psoVertical);
  TPlayerSlider = class(TCustomControl)
  private
    FMin, FMax, FPosition, FLineSize, FPageSize, FWheelDelta: Integer;
    FOrientation: TPlayerSliderOrientation;
    FOnChange: TNotifyEvent;
    FHovered: Boolean;
    procedure SetMin(Value: Integer);
    procedure SetMax(Value: Integer);
    procedure SetPosition(Value: Integer);
    procedure UpdateFromPointer(X, Y: Integer);
    procedure WMPaintBackground(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMMouseWheel(var Msg: TWMMouseWheel); message WM_MOUSEWHEEL;
    procedure CMEnabledChanged(var Msg: TMessage); message CM_ENABLEDCHANGED;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    // A width change repaints everything; old pixels stayed on screen otherwise.
    procedure Resize; override;
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
  published
    property Align;
    property Anchors;
    property Enabled;
    property TabOrder;
    property TabStop default True;
    property Visible;
    property Min: Integer read FMin write SetMin default 0;
    property Max: Integer read FMax write SetMax default 10;
    property Position: Integer read FPosition write SetPosition default 0;
    property LineSize: Integer read FLineSize write FLineSize default 1;
    property PageSize: Integer read FPageSize write FPageSize default 2;
    property Orientation: TPlayerSliderOrientation read FOrientation write FOrientation default psoHorizontal;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
    property OnMouseUp;
  end;

  TIconKind = (
    ikNone,
    ikPlay,
    ikPause,
    ikStop,
    ikPrev,
    ikNext,
    ikJumpBack,
    ikJumpFwd,
    ikStep,
    ikABRepeat,
    ikVolume,
    ikMute,
    ikEqualizer,
    ikPlaylist,
    ikFullscreen,
    ikRestore,
    ikMinimize,
    ikMaximize,
    ikClose,
    ikAdd,
    ikRemove,
    ikClear,
    ikRepeat,
    ikRepeatOne,
    ikShuffle,
    ikSpeed,
    ikSettings, ikHome, ikTV, ikFilm, ikSeries, ikStar, ikStarFilled, ikGrid, ikReturnToPlayer, ikProfile, ikHeart, ikLiveBroadcast, ikChevronRight, ikChevronLeft, ikChevronDown, ikMenu
  );

var
  DP_COLOR_BG: TColor = $00181818;
  DP_COLOR_SURFACE: TColor = $00202020;
  DP_COLOR_ELEVATED: TColor = $00292929;
  DP_COLOR_HOVER: TColor = $00343434;
  DP_COLOR_BORDER: TColor = $00383838;
  DP_COLOR_SCROLL: TColor = $00787878;
  DP_COLOR_TEXT: TColor = $00ECECEC;
  DP_COLOR_MUTED: TColor = $00ABABAB;
  DP_COLOR_ACCENT: TColor = $00FFCD60;
  DP_COLOR_ACCHOVER: TColor = $00FFDA85;
  DP_COLOR_ACCPRESS: TColor = $00D8A842;
  DP_COLOR_ACCSOFT: TColor = $00383838;
  DP_COLOR_HEAD_A: TColor = $00181818;
  DP_COLOR_HEAD_B: TColor = $00181818;
  PlayerLightTheme: Boolean = False;

type
  // 1. Modern Vector Button with crisp GDI+ anti-aliased icon rendering
  // The player's own set, then the families of IconSets in the same order.
  TDockIcons = (diModern, diFluent, diFluentFilled, diMaterial, diPhosphor, diPhosphorFill,
    diPhosphorDuotone, diMingCute);
  TDockShape = (dhAutomatic, dhCircle, dhRounded, dhSquare);
  TDockBack = (dbHover, dbAlways, dbNone);
  TDockPlay = (dpFilled, dpTinted, dpOutlined, dpPlain);
  // How the buttons of the control bar look; one for the whole program.
  TDockLook = record
    Icons: TDockIcons;
    Shape: TDockShape;
    Back: TDockBack;
    Frame: Boolean;
    IconSize: Integer; // 0 small, 1 normal, 2 large
    AccentIcons: Boolean;
    Play: TDockPlay;
  end;

  TModernVectorButton = class(TGraphicControl)
  private
    FIsHovered: Boolean;
    FHoverAmount: Single;
    FHoverTimer: TTimer;
    FPressAmount, FSwapAmount: Single;
    FMotionAt: Double;
    FOldIcon: TIconKind;
    FHaloRoom: Integer;
    FTile, FSoftAccent, FDockButton, FQuickHover: Boolean;
    FIsPressed: Boolean;
    FIsAccent: Boolean;
    FIsCircular: Boolean;
    FIsActive: Boolean;
    FCornerRadius: Single;
    FIconKind: TIconKind;
    FPremiumIcon: Boolean;
    FBadgeText: string;
    FOverlayIcon: Boolean;
    FSubtleBadge: Boolean;
    FCaptionPointSize: Single;
    FNavigationRow, FNavigationAuxHover, FNavigationHasArrow, FNavigationArrow: Boolean;
    procedure SetNavigationAuxHover(Value: Boolean);
    procedure SetCaptionPointSize(const Value: Single);
    procedure HoverTick(Sender: TObject);
    procedure StartMotion;
    procedure CMHitTest(var Msg: TCMHitTest); message CM_HITTEST;
    procedure SetIconKind(const Value: TIconKind);
    procedure SetPremiumIcon(const Value: Boolean);
    procedure SetIsAccent(const Value: Boolean);
    procedure SetIsCircular(const Value: Boolean);
    procedure SetIsActive(const Value: Boolean);
    procedure SetBadgeText(const Value: string);
    procedure SetCornerRadius(const Value: Single);
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    function CreateRoundRectPath(X, Y, W, H, Radius: Single): TGPGraphicsPath;

  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    // Stroke weight factor for outline icons (1 = default Size/12 pen).
    IconStrokeScale: Single;
    // Free pixels around a round button for the halo; they do not take clicks.
    // Resting tile behind the icon.
    property Tile: Boolean read FTile write FTile;
    // A see-through accent tile with an accent icon.
    property SoftAccent: Boolean read FSoftAccent write FSoftAccent;
    // Follows DockLook.
    property DockButton: Boolean read FDockButton write FDockButton;
    // The highlight leaves at once with the pointer.
    property IsHovered: Boolean read FIsHovered;
    property QuickHover: Boolean read FQuickHover write FQuickHover;
    property HaloRoom: Integer read FHaloRoom write FHaloRoom;
    procedure DrawVectorIcon(G: TGPGraphics; Kind: TIconKind; CX, CY, Size: Single; PenColor, FillColor: TGPColor);
    constructor Create(AOwner: TComponent); override;
  published
    property Align;
    property Anchors;
    property Caption;
    property Font;
    property OnClick;
    property OnMouseEnter;
    property OnMouseLeave;
    property ShowHint;
    property Hint;
    property Enabled;
    property Visible;
    property IconKind: TIconKind read FIconKind write SetIconKind default ikNone;
    property PremiumIcon: Boolean read FPremiumIcon write SetPremiumIcon default False;
    property IsAccent: Boolean read FIsAccent write SetIsAccent default False;
    property IsCircular: Boolean read FIsCircular write SetIsCircular default False;
    property IsActive: Boolean read FIsActive write SetIsActive default False;
    property CornerRadius: Single read FCornerRadius write SetCornerRadius;
    property BadgeText: string read FBadgeText write SetBadgeText;
    property NavigationAuxHover: Boolean read FNavigationAuxHover write SetNavigationAuxHover default False;
    property NavigationArrow: Boolean read FNavigationArrow write FNavigationArrow default False;
    property NavigationHasArrow: Boolean read FNavigationHasArrow write FNavigationHasArrow default False;
    property NavigationRow: Boolean read FNavigationRow write FNavigationRow default False;
    property OverlayIcon: Boolean read FOverlayIcon write FOverlayIcon default False;
    property SubtleBadge: Boolean read FSubtleBadge write FSubtleBadge default False;
    property CaptionPointSize: Single read FCaptionPointSize write SetCaptionPointSize;
  end;

  TPlayerTextButton = class(TCustomControl)
  private
    FIsHovered: Boolean;
    FIsPressed: Boolean;
    FFade: TTimer;
    FFadeAt: Double;
    FIsAccent: Boolean;
    FCornerRadius: Single;
    FDefault, FCancel: Boolean;
    FFlat: Boolean;
    FEllipsisIcon: Boolean;
    FHasGlyph, FIconOnly: Boolean;
    FGlyph: TUiGlyph;
    FModalResult: TModalResult;
    procedure SetIconOnly(Value: Boolean);
    function InkColor: TColor;
    procedure StartFade;
    procedure FadeTick(Sender: TObject);
    procedure SetIsAccent(const Value: Boolean);
    procedure SetCornerRadius(const Value: Single);
    procedure SetDefault(Value: Boolean);
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure CMDialogKey(var Msg: TCMDialogKey); message CM_DIALOGKEY;
    procedure CMDialogChar(var Msg: TCMDialogChar); message CM_DIALOGCHAR;
    procedure CMFocusChanged(var Msg: TMessage); message CM_FOCUSCHANGED;
    procedure CMEnabledChanged(var Msg: TMessage); message CM_ENABLEDCHANGED;
    procedure CMTextChanged(var Msg: TMessage); message CM_TEXTCHANGED;
  protected
    FHoverAmount, FPressAmount: Single;
    // A width change repaints everything; old pixels stayed on screen otherwise.
    procedure Resize; override;
    procedure Paint; override;
    procedure Click; override;
    function MoveParts(Elapsed: Double): Boolean; virtual; // True while more is to come
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    Danger: Boolean; // the main button of a deletion
    procedure UseGlyph(Glyph: TUiGlyph); // an icon before the caption
    function NeededWidth: Integer;       // with icon and caption
    property IconOnly: Boolean read FIconOnly write SetIconOnly;
    constructor Create(AOwner: TComponent); override;
  published
    property Caption;
    property Font;
    property OnClick;
    property ShowHint;
    property Hint;
    property Enabled;
    property Visible;
    property Anchors;
    property TabOrder;
    property TabStop default True;
    property IsAccent: Boolean read FIsAccent write SetIsAccent default False;
    property CornerRadius: Single read FCornerRadius write SetCornerRadius;
    property Flat: Boolean read FFlat write FFlat default False;
    property EllipsisIcon: Boolean read FEllipsisIcon write FEllipsisIcon default False;
    property Default: Boolean read FDefault write SetDefault default False;
    property Cancel: Boolean read FCancel write FCancel default False;
    property ModalResult: TModalResult read FModalResult write FModalResult default mrNone;
  end;

  TPlayerCheckBox = class(TPlayerTextButton)
  private
    FState: TCheckBoxState;
    FKnob: Single;
    procedure PaintSwitch;
    function GetChecked: Boolean;
    procedure SetChecked(Value: Boolean);
    procedure SetState(Value: TCheckBoxState);
    procedure BMClick(var Msg: TMessage); message BM_CLICK;
  protected
    procedure Paint; override;
    procedure Click; override;
    function MoveParts(Elapsed: Double): Boolean; override;
  published
    property Checked: Boolean read GetChecked write SetChecked stored False;
    property State: TCheckBoxState read FState write SetState default cbUnchecked;
  end;

  { Lightweight windowless checkbox (TGraphicControl) sharing TPlayerCheckBox visuals }
  TPlayerGraphicCheckBox = class(TGraphicControl)
  private
    FState: TCheckBoxState;
    function GetChecked: Boolean;
    procedure SetChecked(Value: Boolean);
    procedure SetState(Value: TCheckBoxState);
    procedure CMTextChanged(var Msg: TMessage); message CM_TEXTCHANGED;
    procedure CMEnabledChanged(var Msg: TMessage); message CM_ENABLEDCHANGED;
  protected
    procedure Paint; override;
    procedure Click; override;
  public
    constructor Create(AOwner: TComponent); override;
  published
    property Caption;
    property Enabled;
    property Font;
    property Hint;
    property ParentFont;
    property ParentShowHint;
    property ShowHint;
    property Visible;
    property OnClick;
    property Checked: Boolean read GetChecked write SetChecked stored False;
    property State: TCheckBoxState read FState write SetState default cbUnchecked;
  end;

  // 2. Modern Anti-Aliased Seek Bar with glowing accent fill and smooth thumb
  TOnSeekEvent = procedure(Sender: TObject; NewPosition: Single) of object;
  TSeekHoverEvent = procedure(Sender: TObject; Pos: Single; ScreenPt: TPoint) of object;

  TModernSeekBar = class(TGraphicControl)
  private
    FPosition: Single;     // 0.0 to 1.0
    FBuffered: Single;     // 0.0 to 1.0
    FTotalTimeMs: Int64;
    FIsDragging: Boolean;
    FHoverAmount: Single;
    FEase: TTimer;
    FEaseAt, FGlideAt, FGlideMs: Double;
    FShown, FGlideFrom: Single; // where the knob is drawn on its way to FPosition
    FGliding: Boolean;
    FIsHovered: Boolean;
    FHoverPos: Single;
    FDragSeekX: Integer; // last X sent while dragging
    FOnSeek: TOnSeekEvent;
    FOnHover: TSeekHoverEvent;
    FOnLeave: TNotifyEvent;
    FLeaveCheck: TTimer;
    FMarkers: TArray<Single>;
    FDockStyle: TDockStyle;
    FChapterNames: TArray<string>;
    FOnMoved: TNotifyEvent;
    FTextColour, FTrackColour: TColor;
    FFontName: string;
    FRightToLeft: Boolean;
    procedure MoveShown(OldPosition: Single; Limit: Double);
    procedure StartHoverEase;
    procedure EaseTick(Sender: TObject);
    procedure SetDockStyle(Value: TDockStyle);
    procedure SetMarkers(const Value: TArray<Single>);
    procedure ConfirmMouseLeave(Sender: TObject);
    procedure SetPosition(const Value: Single);
    procedure SetBuffered(const Value: Single);
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    function PosFromX(X: Integer): Single;
  protected
    function CursorOverBar: Boolean; virtual;
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure HandleMouseWheel(WheelDelta: Integer);
    // Chapter/bookmark ticks, 0..1 of the duration (empty = none).
    property Markers: TArray<Single> read FMarkers write SetMarkers;
    // Control bar theme drawing; dsClassic leaves the standard bar.
    property DockStyle: TDockStyle read FDockStyle write SetDockStyle;
    property ChapterNames: TArray<string> read FChapterNames write FChapterNames;
    property OnMoved: TNotifyEvent read FOnMoved write FOnMoved;
    property TextColour: TColor read FTextColour write FTextColour;
    property TrackColour: TColor read FTrackColour write FTrackColour;
    property FontName: string read FFontName write FFontName;
    property RightToLeft: Boolean read FRightToLeft write FRightToLeft;
  published
    property Position: Single read FPosition write SetPosition;
    property Shown: Single read FShown;
    property Buffered: Single read FBuffered write SetBuffered;
    property TotalTimeMs: Int64 read FTotalTimeMs write FTotalTimeMs;
    property IsDragging: Boolean read FIsDragging;
    property OnSeek: TOnSeekEvent read FOnSeek write FOnSeek;
    property OnHover: TSeekHoverEvent read FOnHover write FOnHover;
    property OnLeave: TNotifyEvent read FOnLeave write FOnLeave;
    property ShowHint;
    property Enabled;
    property Visible;
  end;

  // 3. Modern Anti-Aliased Volume Slider
  TOnVolumeChangeEvent = procedure(Sender: TObject; Volume: Integer) of object;

  TModernVolumeSlider = class(TGraphicControl)
  private
    FVolume: Integer;      // 0 to 100
    FIsDragging: Boolean;
    FIsHovered: Boolean;
    FOnVolumeChange: TOnVolumeChangeEvent;
    FVertical: Boolean;
    FMuted: Boolean;
    FShown: Single; // the level drawn, on its way to the real one
    FHoverAmount: Single;
    FEase: TTimer;
    FEaseAt: Double;
    procedure Animate;
    procedure EaseTick(Sender: TObject);
    procedure SetMuted(Value: Boolean);
    procedure SetVolume(const Value: Integer);
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    function VolFromX(X: Integer): Integer;
    procedure ChangeFromPointer(X: Integer);
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure HandleMouseWheel(WheelDelta: Integer);
  published
    property Volume: Integer read FVolume write SetVolume default 100;
    // The bar runs down to its end and stays closed; Volume is kept, and any
    // change by the user opens it again.
    property Muted: Boolean read FMuted write SetMuted default False;
    property IsDragging: Boolean read FIsDragging;
    property OnVolumeChange: TOnVolumeChangeEvent read FOnVolumeChange write FOnVolumeChange;
    // Same look, drawn bottom-to-top (mini player volume popup).
    property Vertical: Boolean read FVertical write FVertical default False;
    property ShowHint;
    property Enabled;
    property Visible;
  end;

  // 4. Modern Curved Card Panel Container
  TDockDecorate = procedure(Sender: TObject; Canvas: TCanvas) of object;

  TModernCardPanel = class(TCustomControl)
  private
    FCornerRadius: Single;
    FBorderColor: TColor;
    FCardColor: TColor;
    FFlushRight: Boolean;
    FFlushLeft: Boolean;
    FOnDecorate: TDockDecorate;
    procedure SetCornerRadius(const Value: Single);
    procedure SetBorderColor(const Value: TColor);
    procedure SetCardColor(const Value: TColor);
    procedure SetFlushRight(const Value: Boolean);
    procedure SetFlushLeft(const Value: Boolean);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure UpdateRegion;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure CreateWnd; override;
  public
    constructor Create(AOwner: TComponent); override;
  published
    property Align;
    property Anchors;
    property OnDecorate: TDockDecorate read FOnDecorate write FOnDecorate;
    property CornerRadius: Single read FCornerRadius write SetCornerRadius;
    property BorderColor: TColor read FBorderColor write SetBorderColor default $00383838;
    property CardColor: TColor read FCardColor write SetCardColor default $00202020;
    property FlushRight: Boolean read FFlushRight write SetFlushRight default False;
    property FlushLeft: Boolean read FFlushLeft write SetFlushLeft default False;
    property Visible;
    property OnMouseDown;
    property OnMouseMove;
    property OnMouseLeave;
    property OnMouseUp;
  end;

  // 5. Modern Draggable Title Bar with Gradient
  TModernTitleBar = class(TCustomControl)
  private
    FTitleText: string;
    FIconBitmap: TBitmap;
    FAppIconImage: TGPImage;
    procedure SetTitleText(const Value: string);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure DblClick; override;
    procedure WMNCHitTest(var Msg:TWMNCHitTest); message WM_NCHITTEST;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetIcon(AIcon: TIcon);
    procedure LoadAppIcon(const APath: string);
    procedure LoadAppIconFromResource(const ResName: string = 'APP_ICON_PNG');
  published
    property Align;
    property TitleText: string read FTitleText write SetTitleText;
    property Visible;
  end;

  // 6. Modern Context Menu & Dropdown Styler (DriverPack-Modern Dark Theme)
  TModernMenuStyler = class
  public
    class procedure Apply(AMenu: TPopupMenu); overload;
    class procedure Apply(AMenu: TMainMenu); overload;
    class procedure ApplyToItem(Item: TMenuItem);
    class procedure MeasureMenuItem(Sender: TObject; ACanvas: TCanvas; var Width, Height: Integer);
    class procedure DrawMenuItem(Sender: TObject; ACanvas: TCanvas; ARect: TRect; State: TOwnerDrawState);
  end;

// Motion of small parts: measured time, fast start, soft landing.
function MotionClock: Double; // milliseconds
function MotionCurve(Progress: Single): Single;
function MixColor(A, B: TColor; Amount: Single): TColor;

// One rule for every button (owner): the pointer moves the colour one step
// towards the text colour, a press one more equal step the same way. Accent
// buttons take the same two steps. Nothing ever jumps back or turns black.
function ButtonFill(Accent: Boolean; Hover, Press: Single): TColor;
function ButtonEdge(Accent: Boolean; Hover, Press: Single): TColor;
// What is chosen (capsule, menu row, list row, card) has one colour everywhere;
// Near = 1 under the pointer.
// The chosen row or tile: a calm neutral step above its surface, never a
// coloured block or an outline.
// A filled round shape in the brush colour of the canvas; GDI alone draws steps.
procedure SmoothRound(Canvas: TCanvas; L, T, R, B, Diameter: Single);
function SelectedFill(Near: Single = 0): TColor;
// Keyboard focus is drawn only while the keyboard is being used.
function ShowsFocus(Control: TWinControl): Boolean;
var KeyboardInUse: Boolean = False;

const
  // Asks a drawn surface whether the client point in LParam is free of buttons
  // and may move the window. Answer 1.
  CM_DRAGSPOT = $0400 + $5C1;

// True for a group box drawn as a card (SettingsCards), and the colour that
// is behind a control.
function CardParent(Control: TControl): Boolean;
function ColorBehind(Control: TControl): TColor;

// The answers of every window: at its end, Cancel first and the main one last,
// both as wide as the longer words need (design units). One main button in the
// accent colour, the others calm, red only where something is deleted. What
// applies at once has no answers, and tools stand in the first line.
const
  AnswerHeight = 36;
  AnswerGap = 10;
  AnswerRadius = 10;
function AnswerWidth(const Buttons: array of TPlayerTextButton): Integer;

// Close buttons: a see-through red under the pointer; no rim, and the cross
// keeps its own colour (owner).
const
  CloseButtonRed = TColor($005045FF); // #FF4550
  CloseButtonHover = 0.3;
  CloseButtonPress = 0.44;
  // Title bar of every window: as tall as the one of Windows, with the player's
  // own rounded buttons in it (owner).
  TitleBarHeight = 32;
  TitleButtonWidth = 30;
  TitleButtonHeight = 26;
  TitleButtonGap = 4;
  TitleButtonEdge = 6;
  TitleButtonRadius = 6;
  DockIconScale: array[0..2] of Single = (0.86, 1, 1.18);

var DockLook: TDockLook = (Icons: diModern; Shape: dhAutomatic; Back: dbHover; Frame: False;
  IconSize: 1; AccentIcons: False; Play: dpFilled);

// Two joined notes for music without a cover, centred in a square tile.
procedure PaintMusicNote(G: TGPGraphics; X, Y, Side: Single; Colour: TGPColor);

// The rounded frame of the picture: covers the four corners with the window
// colour, smoothly. Radius in pixels.
const PictureRadius = 14; // the same curve as the control bar
procedure PaintPictureCorners(DC: HDC; W, H, Radius: Integer);
// The same shape for what is not painted by the player (moving video).
function PictureRegion(W, H, Radius: Integer): HRGN;

// Utility functions
function MakeGDIColor(DelphiColor: TColor; Alpha: Byte = 255): TGPColor;
procedure PaintMediaSlider(DC: HDC; const Bounds: TRect; Position, Buffered, Zero: Single;
  Vertical, Hovered, Enabled: Boolean; DPI: Integer; Boost: Single = 0; Glow: Single = -1);
// The room a switch with its words needs.
function SwitchWidth(Box: TPlayerCheckBox): Integer;
// The one switch of the program, 28 x 14 at 96 dpi, with its corner at X, Y.
// At: 0 off, 1 on. Near: the pointer.
procedure DrawSwitch(G: TGPGraphics; X, Y, U, At, Near: Single; Enabled, RTL: Boolean);
// The one place and shape of the buttons at the top corner of every window:
// Index 0 closes, 1 stands beside it.
procedure PlaceTitleButton(Button: TModernVectorButton; Index, HostWidth: Integer);
procedure EnableDwmRoundedCorners(Wnd: HWND);
procedure EnableWindows11DarkMenus(AFormHandle: HWND);


// The single player icon set, shared by every surface that draws these actions.
function DrawDockIcon(G: TGPGraphics; Kind: TIconKind; CX, CY, Size, StrokeScale: Single;
  Ink: TGPColor): Boolean;

implementation

uses PlayerLanguage, Winapi.ActiveX, PremiumIcons;

var
  GCachedAppIcon: TGPBitmap = nil;
  GCachedAppIconName: string = '';
  DrawingIcons: TDockIcons = diModern; // the set DrawDockIcon uses right now

function MakeGDIColor(DelphiColor: TColor; Alpha: Byte = 255): TGPColor;
var
  RGBVal: Longint;
begin
  RGBVal := ColorToRGB(DelphiColor);
  Result := MakeColor(Alpha, GetRValue(RGBVal), GetGValue(RGBVal), GetBValue(RGBVal));
end;

function MotionClock: Double;
var Counter, Frequency: Int64;
begin
  QueryPerformanceCounter(Counter);
  QueryPerformanceFrequency(Frequency);
  Result := Counter * 1000.0 / Frequency;
end;

function MotionCurve(Progress: Single): Single;
begin
  Progress := EnsureRange(Progress, 0.0, 1.0);
  Result := 3 * Power(Progress, 2 / 3) - 2 * Progress;
end;

function MixColor(A, B: TColor; Amount: Single): TColor;
begin
  A := ColorToRGB(A); B := ColorToRGB(B);
  Result := RGB(Round(GetRValue(A) + (GetRValue(B) - GetRValue(A)) * Amount),
    Round(GetGValue(A) + (GetGValue(B) - GetGValue(A)) * Amount),
    Round(GetBValue(A) + (GetBValue(B) - GetBValue(A)) * Amount));
end;

function ButtonFill(Accent: Boolean; Hover, Press: Single): TColor;
begin
  if Accent then
    Result := MixColor(MixColor(DP_COLOR_ACCENT, DP_COLOR_ACCHOVER, MotionCurve(Hover)), DP_COLOR_ACCPRESS, MotionCurve(Press))
  else Result := MixColor(DP_COLOR_SURFACE, DP_COLOR_TEXT, 0.085 + 0.06 * MotionCurve(Hover) + 0.06 * MotionCurve(Press));
end;

function ButtonEdge(Accent: Boolean; Hover, Press: Single): TColor;
begin
  Result := ButtonFill(Accent, Hover, Press);
  if not Accent then Result := MixColor(Result, DP_COLOR_TEXT, 0.07);
end;

function SelectedFill(Near: Single): TColor;
begin
  Result := MixColor(DP_COLOR_ELEVATED, DP_COLOR_TEXT, 0.085 + 0.045 * Near);
end;

function ShowsFocus(Control: TWinControl): Boolean;
begin
  Result := KeyboardInUse and Control.HandleAllocated and Control.Focused;
end;

function CardParent(Control: TControl): Boolean;
begin
  Result := (Control is TCustomGroupBox) and (TCustomGroupBox(Control).HelpKeyword = 'card');
end;

function ColorBehind(Control: TControl): TColor;
begin
  Result := DP_COLOR_SURFACE;
  var Host := Control.Parent;
  if Control.HelpKeyword = 'oncard' then Result := DP_COLOR_ELEVATED // the card is drawn by its host
  else if Host is TModernCardPanel then Result := TModernCardPanel(Host).CardColor
  else if Host is TPanel then Result := TPanel(Host).Color
  else if CardParent(Host) then Result := DP_COLOR_ELEVATED
  else if Host is TCustomForm then Result := TCustomForm(Host).Color;
end;

function AnswerWidth(const Buttons: array of TPlayerTextButton): Integer;
begin
  Result := 104;
  for var Button in Buttons do
    if (Button <> nil) and Button.Visible then
    begin
      Button.CornerRadius := AnswerRadius;
      Result := Max(Result, MulDiv(Button.NeededWidth, 96, Button.CurrentPPI) + 12);
    end;
end;

procedure PaintMusicNote(G: TGPGraphics; X, Y, Side: Single; Colour: TGPColor);
// One closed shape, so a see-through colour stays even where the parts meet.
const
  // Drawn on a 24-unit grid: stem, beam, stem.
  Outline: array[0..7, 0..2] of Single = ( // X, Y, corner radius
    (8.3, 18.2, 0), (8.3, 5.9, 1.3), (20.5, 3.2, 1.3), (20.5, 16.0, 0),
    (18.9, 16.0, 0), (18.9, 7.9, 0.35), (9.9, 9.9, 0.35), (9.9, 18.2, 0));
begin
  var K: Single := Side * 0.5 / 24;
  var OX: Single := X + Side / 2 - 12.1 * K;
  var OY: Single := Y + Side / 2 - 12.0 * K;
  var Path := TGPGraphicsPath.Create(FillModeWinding);
  var Brush := TGPSolidBrush.Create(Colour);
  try
    Path.StartFigure;
    var Px: Single := 0; var Py: Single := 0;
    for var I := 0 to 7 do
    begin
      var CX: Single := Outline[I, 0]; var CY: Single := Outline[I, 1]; var R: Single := Outline[I, 2];
      var BX: Single := Outline[(I + 7) mod 8, 0] - CX; var BY: Single := Outline[(I + 7) mod 8, 1] - CY;
      var NX: Single := Outline[(I + 1) mod 8, 0] - CX; var NY: Single := Outline[(I + 1) mod 8, 1] - CY;
      var BL: Single := Sqrt(BX * BX + BY * BY); var NL: Single := Sqrt(NX * NX + NY * NY);
      var InX: Single := OX + (CX + BX / BL * R) * K; var InY: Single := OY + (CY + BY / BL * R) * K;
      var OutX: Single := OX + (CX + NX / NL * R) * K; var OutY: Single := OY + (CY + NY / NL * R) * K;
      if I > 0 then Path.AddLine(Px, Py, InX, InY);
      if R > 0 then Path.AddBezier(InX, InY, (InX + 2 * (OX + CX * K)) / 3, (InY + 2 * (OY + CY * K)) / 3,
        (OutX + 2 * (OX + CX * K)) / 3, (OutY + 2 * (OY + CY * K)) / 3, OutX, OutY);
      Px := OutX; Py := OutY;
    end;
    Path.CloseFigure;
    // The heads lean upwards, like printed notes.
    for var I := 0 to 1 do
    begin
      var CX: Single := OX + (6.75 + 10.6 * I) * K; var CY: Single := OY + (18.35 - 2.2 * I) * K;
      var Head := TGPGraphicsPath.Create;
      var Turn := TGPMatrix.Create;
      try
        Head.AddEllipse(CX - 3.35 * K, CY - 2.55 * K, 6.7 * K, 5.1 * K);
        Turn.RotateAt(-20, MakePoint(CX, CY));
        Head.Transform(Turn);
        Path.AddPath(Head, False);
      finally Turn.Free; Head.Free; end;
    end;
    G.FillPath(Brush, Path);
  finally Brush.Free; Path.Free; end;
end;

procedure PaintPictureCorners(DC: HDC; W, H, Radius: Integer);
begin
  if (W < Radius * 2) or (H < Radius * 2) then Exit;
  var G := TGPGraphics.Create(DC);
  var Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_BG));
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    var D: Single := Radius * 2;
    for var Corner := 0 to 3 do
    begin
      var CX: Single := 0; var CY: Single := 0; var AX: Single := 0; var AY: Single := 0;
      if Corner in [1, 2] then begin CX := W; AX := W - D; end;
      if Corner in [2, 3] then begin CY := H; AY := H - D; end;
      var Path := TGPGraphicsPath.Create;
      try
        Path.AddArc(AX, AY, D, D, 180 + 90 * Corner, 90);
        Path.AddLine(CX, CY, CX, CY);
        Path.CloseFigure;
        G.FillPath(Brush, Path);
      finally Path.Free; end;
    end;
  finally Brush.Free; G.Free; end;
end;

function PictureRegion(W, H, Radius: Integer): HRGN;
begin
  Radius := Min(Radius, Min(W, H) div 2);
  Result := CreateRectRgn(0, Radius, W, H - Radius);
  for var Y := 0 to Radius - 1 do
  begin
    // Only pixels wholly outside the curve are left out.
    var Rise: Single := Radius - Y - 1;
    var Inset := Max(0, Trunc(Radius - Sqrt(Max(0, Radius * Radius - Rise * Rise))));
    for var Row in TArray<Integer>.Create(Y, H - 1 - Y) do
    begin
      var Line := CreateRectRgn(Inset, Row, W - Inset, Row + 1);
      CombineRgn(Result, Result, Line, RGN_OR);
      DeleteObject(Line);
    end;
  end;
end;

procedure MoveToward(var Value: Single; Target: Single; Duration, Elapsed: Double);
begin
  if Value < Target then Value := Min(Target, Value + Elapsed / Duration)
  else Value := Max(Target, Value - Elapsed / Duration);
end;

procedure PaintMediaSlider(DC: HDC; const Bounds: TRect; Position, Buffered, Zero: Single;
  Vertical, Hovered, Enabled: Boolean; DPI: Integer; Boost: Single = 0; Glow: Single = -1);
var G: TGPGraphics; Pen: TGPPen; Brush: TGPSolidBrush;
    Scale, Padding, Radius, X, Y: Single; Accent, Core: TColor;
  function At(Value: Single): TGPPointF;
  begin
    Value := EnsureRange(Value, 0.0, 1.0);
    if Vertical then
    begin Result.X := (Bounds.Left + Bounds.Right) / 2;
      Result.Y := Bounds.Bottom - Padding - (Bounds.Height - Padding * 2) * Value; end
    else begin Result.X := Bounds.Left + Padding + (Bounds.Width - Padding * 2) * Value;
      Result.Y := (Bounds.Top + Bounds.Bottom) / 2; end;
  end;
  procedure Segment(Color: TColor; First, Last: Single);
  begin
    var A := At(First); var B := At(Last);
    Pen.SetColor(MakeGDIColor(Color));
    if Abs(First - Last) > 0.0001 then G.DrawLine(Pen, A.X, A.Y, B.X, B.Y);
  end;
begin
  Scale := DPI / 96;
  Padding := Round(10 * Scale);
  if Glow < 0 then Glow := Ord(Hovered);
  if not Enabled then Glow := 0;
  Glow := MotionCurve(Glow);
  Radius := (5.5 + Glow) * Scale;
  var Thick: Single := (4 + 1.2 * Glow) * Scale;
  var Center := At(Position);
  X := Center.X; Y := Center.Y;
  Accent := DP_COLOR_ACCENT; Core := clWhite;
  Boost := EnsureRange(Boost,0.0,1.0);
  if Boost>0 then Accent := RGB(
    Round(96+(255-96)*Boost), Round(205+(96-205)*Boost), Round(255+(96-255)*Boost));
  if not Enabled then begin Accent := DP_COLOR_SCROLL; Core := DP_COLOR_MUTED; end;
  G := TGPGraphics.Create(DC);
  Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), Thick);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
    Pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
    Segment(DP_COLOR_BORDER, 0, 1);
    if Buffered > 0 then Segment(DP_COLOR_HOVER, 0, Buffered);
    if (Boost>0) and not Vertical and Enabled then
    begin
      var MidPos := Min(Position, 0.5);
      if Position > 0.5 then
        Pen.SetLineCap(LineCapRound, LineCapFlat, DashCapFlat);
      Segment(DP_COLOR_ACCENT, 0, MidPos);
      Pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
      if Position > 0.5 then
      begin
        var A:=At(0.5); var B:=At(Position);
        var GradientStart:=A; GradientStart.X:=GradientStart.X-2*Scale;
        var GradientEnd:=B; GradientEnd.X:=GradientEnd.X+2*Scale;
        var Gradient:=TGPLinearGradientBrush.Create(GradientStart,GradientEnd,MakeGDIColor(DP_COLOR_ACCENT),MakeGDIColor(Accent));
        var GradientPen:=TGPPen.Create(Gradient,Thick);
        try
          Gradient.SetWrapMode(WrapModeClamp);
          GradientPen.SetLineCap(LineCapFlat,LineCapRound,DashCapFlat);
          G.DrawLine(GradientPen,A.X,A.Y,B.X,B.Y);
        finally GradientPen.Free; Gradient.Free; end;
      end;
    end
    else if Zero < 0 then Segment(Accent, 0, Position)
    else Segment(Accent, Zero, Position);
    if Glow > 0 then
    begin
      Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT, Round(40 * Glow)));
      var Halo := Radius + 4 * Glow * Scale;
      try G.FillEllipse(Brush, X - Halo, Y - Halo, 2 * Halo, 2 * Halo);
      finally Brush.Free; end;
    end;
    Brush := TGPSolidBrush.Create(MakeGDIColor(Core));
    try G.FillEllipse(Brush, X - Radius, Y - Radius, 2 * Radius, 2 * Radius);
    finally Brush.Free; end;
    Pen.SetColor(MakeGDIColor(Accent));
    Pen.SetWidth(2 * Scale);
    G.DrawEllipse(Pen, X - Radius, Y - Radius, 2 * Radius, 2 * Radius);
  finally Pen.Free; G.Free; end;
end;

{ TModernVectorButton }

constructor TModernVectorButton.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := [csCaptureMouse, csClickEvents];
  FHoverTimer := TTimer.Create(Self);
  FHoverTimer.Enabled := False;
  FHoverTimer.Interval := 16;
  FHoverTimer.OnTimer := HoverTick;
  FSwapAmount := 1;
  FCornerRadius := 8;
  FIsAccent := False;
  FIsCircular := False;
  FIsActive := False;
  FIsHovered := False;
  FIsPressed := False;
  FIconKind := ikNone;
  FBadgeText := '';
  Cursor := crHandPoint;
  Width := 38;
  Height := 38;
  Font.Name := PlayerUIFont;
  Font.Size := 10;
  Font.Color := DP_COLOR_TEXT;
end;

procedure TModernVectorButton.StartMotion;
begin
  if not Assigned(FHoverTimer) then Exit;
  if not FHoverTimer.Enabled then FMotionAt := MotionClock;
  FHoverTimer.Enabled := True;
end;

procedure TModernVectorButton.HoverTick(Sender: TObject);
begin
  // Measured time, so a slow computer shows fewer frames, not slower motion.
  var Now := MotionClock;
  var Elapsed := EnsureRange(Now - FMotionAt, 1, 100);
  FMotionAt := Now;
  if FQuickHover then FHoverAmount := Ord(FIsHovered);
  if FIsHovered then MoveToward(FHoverAmount, 1, 110, Elapsed) else MoveToward(FHoverAmount, 0, 190, Elapsed);
  if FIsPressed then MoveToward(FPressAmount, 1, 80, Elapsed) else MoveToward(FPressAmount, 0, 170, Elapsed);
  MoveToward(FSwapAmount, 1, 230, Elapsed);
  FHoverTimer.Enabled := (FHoverAmount <> Ord(FIsHovered)) or (FPressAmount <> Ord(FIsPressed)) or (FSwapAmount < 1);
  Invalidate;
end;

procedure TModernVectorButton.CMHitTest(var Msg: TCMHitTest);
begin
  inherited;
  if FHaloRoom > 0 then
  begin
    var R := ClientRect;
    R.Inflate(-FHaloRoom, -FHaloRoom);
    if not PtInRect(R, Point(Msg.XPos, Msg.YPos)) then Msg.Result := 0;
  end;
end;

procedure TModernVectorButton.CMMouseEnter(var Msg: TMessage);
begin
  inherited;
  FIsHovered := True;
  StartMotion;
  Invalidate;
end;

procedure TModernVectorButton.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FIsHovered := False;
  StartMotion;
  Invalidate;
end;

procedure TModernVectorButton.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then
  begin
    FIsPressed := True;
    StartMotion;
    Invalidate;
  end;
end;

procedure TModernVectorButton.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then
  begin
    FIsPressed := False;
    StartMotion;
    Invalidate;
  end;
end;

procedure TModernVectorButton.SetIconKind(const Value: TIconKind);
begin
  if FIconKind <> Value then
  begin
    // Play and pause trade places instead of jumping.
    if Visible and (Parent <> nil) and (FIconKind in [ikPlay, ikPause]) and
      (Value in [ikPlay, ikPause]) and not FOverlayIcon then
    begin FOldIcon := FIconKind; FSwapAmount := 0; StartMotion; end;
    FIconKind := Value;
    Invalidate;
  end;
end;

procedure TModernVectorButton.SetPremiumIcon(const Value: Boolean);
begin
  if FPremiumIcon <> Value then
  begin
    FPremiumIcon := Value;
    Invalidate;
  end;
end;

procedure TModernVectorButton.SetIsAccent(const Value: Boolean);
begin
  if FIsAccent <> Value then
  begin
    FIsAccent := Value;
    Invalidate;
  end;
end;

procedure TModernVectorButton.SetIsCircular(const Value: Boolean);
begin
  if FIsCircular <> Value then
  begin
    FIsCircular := Value;
    Invalidate;
  end;
end;

procedure TModernVectorButton.SetIsActive(const Value: Boolean);
begin
  if FIsActive <> Value then
  begin
    FIsActive := Value;
    Invalidate;
  end;
end;

procedure TModernVectorButton.SetBadgeText(const Value: string);
begin
  if FBadgeText <> Value then
  begin
    FBadgeText := Value;
    Invalidate;
  end;
end;

procedure TModernVectorButton.SetCornerRadius(const Value: Single);
begin
  if FCornerRadius <> Value then
  begin
    FCornerRadius := Value;
    Invalidate;
  end;
end;

function TModernVectorButton.CreateRoundRectPath(X, Y, W, H, Radius: Single): TGPGraphicsPath;
var
  D: Single;
begin
  Result := TGPGraphicsPath.Create;
  D := Radius * 2;
  if D > W then D := W;
  if D > H then D := H;
  if D <= 0 then
  begin
    Result.AddRectangle(MakeRect(X, Y, W, H));
    Exit;
  end;

  Result.AddArc(X, Y, D, D, 180, 90);
  Result.AddArc(X + W - D, Y, D, D, 270, 90);
  Result.AddArc(X + W - D, Y + H - D, D, D, 0, 90);
  Result.AddArc(X, Y + H - D, D, D, 90, 90);
  Result.CloseFigure;
end;

// The speaker and waves crossed by one slash: a clean gap in the speaker, and waves that stop short. The
// gap is erased on a 4x layer so it stays anti-aliased on any background.
procedure DrawMutedSpeaker(G: TGPGraphics; CX, CY, Size, Stroke: Single; Ink: TGPColor);
const Scale = 4;
begin
  var Side := Ceil(Size) * Scale;
  var Layer := TGPBitmap.Create(Side, Side, PixelFormat32bppPARGB);
  try
    var L := TGPGraphics.Create(Layer);
    try
      L.SetSmoothingMode(SmoothingModeAntiAlias); L.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      L.SetPixelOffsetMode(PixelOffsetModeHighQuality);
      L.Clear(0);
      DrawPremiumGlyph(L, pgVolume2, Side / 2, Side / 2, Side, Ink, False, Stroke);
      L.ScaleTransform(Side / 24.0, Side / 24.0);
      var Pen := TGPPen.Create(MakeColor(0, 0, 0, 0), Stroke + 1.4);
      var Clear := TGPSolidBrush.Create(MakeColor(0, 0, 0, 0));
      try
        // Keep the speaker only, then open a gap under the slash.
        L.SetCompositingMode(CompositingModeSourceCopy);
        L.FillRectangle(Clear, 13.5, 0.0, 10.5, 24.0);
        L.DrawLine(Pen, 1.6, 4.4, 17.6, 20.4);
        L.SetCompositingMode(CompositingModeSourceOver);
        Pen.SetColor(Ink);
        Pen.SetWidth(Stroke);
        Pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
        L.DrawLine(Pen, 3.0, 3.0, 21.0, 21.0);
        // Both waves stop just short of the slash.
        L.DrawArc(Pen, 7.0, 7.0, 10.0, 10.0, -37.0, 56.0);
        L.DrawArc(Pen, 4.0, 3.0, 18.0, 18.0, -45.0, 74.0);
      finally
        Clear.Free;
        Pen.Free;
      end;
    finally
      L.Free;
    end;
    var State := G.Save;
    try
      G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      G.DrawImage(Layer, MakeRect(CX - Size / 2, CY - Size / 2, Size, Size),
        0, 0, Side, Side, UnitPixel);
    finally
      G.Restore(State);
    end;
  finally
    Layer.Free;
  end;
end;

// Player transport and dock icons on a 24x24 grid: soft filled transport
// shapes, rounded outline volume / fullscreen / playlist / equalizer.
function DrawDockIcon(G: TGPGraphics; Kind: TIconKind; CX, CY, Size, StrokeScale: Single;
  Ink: TGPColor): Boolean;
const Line = 1.7;
var
  P: TGPPen;
  B: TGPSolidBrush;
  Path: TGPGraphicsPath;

  // Fill plus a round-joined pen of the same ink rounds the corners.
  procedure Triangle(X1, Y1, X2, Y2, X3, Y3: Single);
  var Points: array[0..2] of TGPPointF;
  begin
    Points[0] := MakePoint(X1, Y1); Points[1] := MakePoint(X2, Y2); Points[2] := MakePoint(X3, Y3);
    P.SetWidth(2.4);
    G.FillPolygon(B, PGPPointF(@Points[0]), 3);
    G.DrawPolygon(P, PGPPointF(@Points[0]), 3);
  end;

  procedure Block(X, Y, Width, Height, Radius: Single);
  begin
    Path.Reset;
    Path.AddArc(X, Y, Radius * 2, Radius * 2, 180, 90);
    Path.AddArc(X + Width - Radius * 2, Y, Radius * 2, Radius * 2, 270, 90);
    Path.AddArc(X + Width - Radius * 2, Y + Height - Radius * 2, Radius * 2, Radius * 2, 0, 90);
    Path.AddArc(X, Y + Height - Radius * 2, Radius * 2, Radius * 2, 90, 90);
    Path.CloseFigure;
    G.FillPath(B, Path);
  end;

  procedure Stroke(X1, Y1, X2, Y2, Width: Single);
  begin
    P.SetWidth(Width);
    G.DrawLine(P, X1, Y1, X2, Y2);
  end;

  procedure Outline(X1, Y1, X2, Y2: Single);
  begin
    Stroke(X1, Y1, X2, Y2, Line * StrokeScale);
  end;

  procedure Curve(X1, Y1, X2, Y2, X3, Y3, X4, Y4: Single);
  begin
    P.SetWidth(Line * StrokeScale);
    G.DrawBezier(P, X1, Y1, X2, Y2, X3, Y3, X4, Y4);
  end;

  procedure Elbow(X1, Y1, X2, Y2, X3, Y3: Single);
  begin
    Outline(X1, Y1, X2, Y2);
    Outline(X2, Y2, X3, Y3);
  end;

  procedure Corner(X, Y, DX, DY: Single);
  begin
    // One rounded fullscreen bracket; DX / DY point from the corner inwards.
    Path.Reset;
    Path.AddLine(X + DX * 5, Y, X + DX * 2, Y);
    Path.AddBezier(X + DX * 2, Y, X + DX * 0.9, Y, X, Y + DY * 0.9, X, Y + DY * 2);
    Path.AddLine(X, Y + DY * 2, X, Y + DY * 5);
    P.SetWidth(Line * StrokeScale);
    G.DrawPath(P, Path);
  end;

  procedure Slider(X, KnobY: Single);
  begin
    Stroke(X, 3.5, X, KnobY - 2.3, Line * StrokeScale);
    Stroke(X, KnobY + 2.3, X, 20.5, Line * StrokeScale);
    G.DrawEllipse(P, X - 2.3, KnobY - 2.3, 4.6, 4.6);
  end;

begin
  Result := Kind in [ikPlay, ikPause, ikStop, ikPrev, ikNext, ikJumpBack, ikJumpFwd,
    ikVolume, ikMute, ikEqualizer, ikPlaylist, ikFullscreen,
    ikClose, ikMaximize, ikRestore, ikMinimize, ikAdd, ikRemove, ikClear, ikRepeat,
    ikRepeatOne, ikShuffle];
  if not Result then Exit;
  if (DrawingIcons <> diModern) and (Kind in [ikPlay, ikPause, ikStop, ikPrev, ikNext, ikJumpBack, ikJumpFwd,
    ikVolume, ikMute, ikEqualizer, ikPlaylist, ikFullscreen]) then
  begin
    var Glyph := sgPlay;
    case Kind of
      ikPause: Glyph := sgPause;
      ikStop: Glyph := sgStop;
      ikPrev: Glyph := sgPrev;
      ikNext: Glyph := sgNext;
      ikJumpBack: Glyph := sgRewind;
      ikJumpFwd: Glyph := sgForward;
      ikVolume: Glyph := sgVolume;
      ikMute: Glyph := sgMute;
      ikEqualizer: Glyph := sgEqualizer;
      ikPlaylist: Glyph := sgPlaylist;
      ikFullscreen: Glyph := sgFullscreen;
    end;
    // Same optical size as its neighbours: a full square looks larger than it
    // is, and the transport signs of Material sit small in their grid.
    if DrawingIcons <> diMaterial then
    begin if Glyph = sgStop then Size := Size * 0.8; end
    else if Glyph in [sgPlay, sgPause, sgPrev, sgNext, sgRewind, sgForward] then Size := Size * 1.25;
    DrawFamilyGlyph(G, Ord(DrawingIcons) - 1, Glyph, CX, CY, Size, Ink);
    Exit;
  end;
  case Kind of
    ikVolume: begin DrawPremiumGlyph(G, pgVolume2, CX, CY, Size, Ink, False, Line * StrokeScale); Exit; end;
    ikMute: begin DrawMutedSpeaker(G, CX, CY, Size, Line * StrokeScale, Ink); Exit; end;
    ikPlaylist: begin DrawPremiumGlyph(G, pgListVideo, CX, CY, Size, Ink, False, Line * StrokeScale); Exit; end;
  end;
  var State := G.Save;
  P := TGPPen.Create(Ink, Line);
  B := TGPSolidBrush.Create(Ink);
  Path := TGPGraphicsPath.Create;
  try
    P.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
    P.SetLineJoin(LineJoinRound);
    G.TranslateTransform(CX - Size * 0.5, CY - Size * 0.5);
    G.ScaleTransform(Size / 24.0, Size / 24.0);
    case Kind of
      ikPlay: Triangle(8, 5.5, 18.5, 12, 8, 18.5);
      ikPause:
        begin
          Block(6, 4.5, 4.4, 15, 1.8);
          Block(13.6, 4.5, 4.4, 15, 1.8);
        end;
      ikStop: Block(6, 6, 12, 12, 3);
      ikPrev:
        begin
          Stroke(5.5, 6, 5.5, 18, 2.6);
          Triangle(18.5, 6.2, 10, 12, 18.5, 17.8);
        end;
      ikNext:
        begin
          Triangle(5.5, 6.2, 14, 12, 5.5, 17.8);
          Stroke(18.5, 6, 18.5, 18, 2.6);
        end;
      ikJumpBack:
        begin
          Triangle(11, 6.5, 3.5, 12, 11, 17.5);
          Triangle(20.5, 6.5, 13, 12, 20.5, 17.5);
        end;
      ikJumpFwd:
        begin
          Triangle(3.5, 6.5, 11, 12, 3.5, 17.5);
          Triangle(13, 6.5, 20.5, 12, 13, 17.5);
        end;
      ikFullscreen:
        begin
          Corner(3.5, 3.5, 1, 1); Corner(20.5, 3.5, -1, 1);
          Corner(20.5, 20.5, -1, -1); Corner(3.5, 20.5, 1, -1);
        end;
      ikEqualizer:
        begin
          Slider(5, 14); Slider(12, 8); Slider(19, 15.5);
        end;
      ikClose:
        begin
          Outline(5.5, 5.5, 18.5, 18.5); Outline(18.5, 5.5, 5.5, 18.5);
        end;
      ikMinimize: Outline(5, 12, 19, 12);
      ikMaximize:
        begin
          Elbow(5.5, 5.5, 18.5, 5.5, 18.5, 18.5);
          Elbow(18.5, 18.5, 5.5, 18.5, 5.5, 5.5);
        end;
      ikRestore:
        begin
          Elbow(5, 8.5, 15.5, 8.5, 15.5, 19);
          Elbow(15.5, 19, 5, 19, 5, 8.5);
          Elbow(8.5, 5, 19, 5, 19, 15.5);
        end;
      ikAdd:
        begin
          Outline(5, 12, 19, 12); Outline(12, 5, 12, 19);
        end;
      ikRemove: Outline(5, 12, 19, 12);
      ikClear:
        begin
          Outline(3.5, 6, 20.5, 6);
          Elbow(5.5, 6, 6.5, 20.5, 17.5, 20.5);
          Outline(17.5, 20.5, 18.5, 6);
          Elbow(8.5, 6, 8.5, 3, 15.5, 3);
          Outline(15.5, 3, 15.5, 6);
          Outline(10, 10.5, 10, 16); Outline(14, 10.5, 14, 16);
        end;
      ikRepeat, ikRepeatOne:
        begin
          Elbow(17, 2, 21, 6, 17, 10);
          Outline(21, 6, 7, 6);
          Curve(7, 6, 4.8, 6, 3, 7.8, 3, 11);
          Elbow(7, 22, 3, 18, 7, 14);
          Outline(3, 18, 17, 18);
          Curve(17, 18, 19.2, 18, 21, 16.2, 21, 13);
          if Kind = ikRepeatOne then Elbow(11, 10, 12.5, 10, 12.5, 14);
        end;
      ikShuffle:
        begin
          Elbow(18, 2, 22, 6, 18, 10);
          Elbow(18, 14, 22, 18, 18, 22);
          Outline(2, 18, 3.4, 18);
          Curve(3.4, 18, 4.7, 18, 5.9, 17.4, 6.7, 16.3);
          Outline(6.7, 16.3, 12.8, 7.7);
          Curve(12.8, 7.7, 13.5, 6.6, 14.8, 6, 16.1, 6);
          Outline(16.1, 6, 22, 6);
          Outline(2, 6, 3.9, 6);
          Curve(3.9, 6, 5.4, 6, 6.8, 6.9, 7.5, 8.2);
          Outline(22, 18, 16.1, 18);
          Curve(16.1, 18, 14.8, 18, 13.5, 17.3, 12.8, 16.2);
        end;
    end;
  finally
    Path.Free; B.Free; P.Free;
    G.Restore(State);
  end;
end;

procedure TModernVectorButton.DrawVectorIcon(G: TGPGraphics; Kind: TIconKind; CX, CY, Size: Single; PenColor, FillColor: TGPColor);
var
  Glyph: WideChar;
  GlyphStr: WideString;
  FontFamily: TGPFontFamily;
  FontObj: TGPFont;
  StringFormat: TGPStringFormat;
  LayoutRect: TGPRectF;
  Brush: TGPSolidBrush;
  FontSize: Single;
  P: TGPPen;
  B: TGPSolidBrush;
  Path: TGPGraphicsPath;
  R: Single;
  Points: array[0..2] of TGPPointF;
begin
  var IconScale := IconStrokeScale;
  if IconScale <= 0 then IconScale := 1;
  if not FPremiumIcon and DrawDockIcon(G, Kind, CX, CY, Size, IconScale, PenColor) then Exit;

  // Use the shared vector pack on controls that opt in.

  if FPremiumIcon then
  begin
    case Kind of
      ikPlay: begin DrawPremiumGlyph(G, pgPlay, CX, CY, Size, PenColor); Exit; end;
      ikPause: begin DrawPremiumGlyph(G, pgPause, CX, CY, Size, PenColor); Exit; end;
      ikStop: begin DrawPremiumGlyph(G, pgStop, CX, CY, Size, PenColor); Exit; end;
      ikPrev: begin DrawPremiumGlyph(G, pgSkipBack, CX, CY, Size, PenColor); Exit; end;
      ikNext: begin DrawPremiumGlyph(G, pgSkipForward, CX, CY, Size, PenColor); Exit; end;
      ikJumpBack: begin DrawPremiumGlyph(G, pgRewind, CX, CY, Size, PenColor); Exit; end;
      ikJumpFwd: begin DrawPremiumGlyph(G, pgFastForward, CX, CY, Size, PenColor); Exit; end;
      ikHome:           begin DrawPremiumGlyph(G, pgHouse, CX, CY, Size, PenColor); Exit; end;
      ikTV:             begin DrawPremiumGlyph(G, pgTV, CX, CY, Size, PenColor); Exit; end;
      ikFilm:           begin DrawPremiumGlyph(G, pgFilm, CX, CY, Size, PenColor); Exit; end;
      ikSeries:         begin DrawPremiumGlyph(G, pgClapperboard, CX, CY, Size, PenColor); Exit; end;
      ikHeart:          begin DrawPremiumGlyph(G, pgHeart, CX, CY, Size, PenColor); Exit; end;
      ikStar:           begin DrawPremiumGlyph(G, pgStar, CX, CY, Size, PenColor); Exit; end;
      ikStarFilled:     begin DrawPremiumGlyph(G, pgStar, CX, CY, Size, PenColor, True); Exit; end;
      ikGrid:           begin DrawPremiumGlyph(G, pgGrid2x2, CX, CY, Size, PenColor); Exit; end;
      ikPlaylist:       begin DrawPremiumGlyph(G, pgListVideo, CX, CY, Size, PenColor); Exit; end;
      ikProfile:        begin DrawPremiumGlyph(G, pgUserRound, CX, CY, Size, PenColor); Exit; end;
      ikLiveBroadcast:  begin DrawPremiumGlyph(G, pgRadioTower, CX, CY, Size, PenColor); Exit; end;
      ikChevronRight:   begin DrawPremiumGlyph(G, pgChevronRight, CX, CY, Size, PenColor); Exit; end;
      ikChevronLeft:    begin DrawPremiumGlyph(G, pgChevronLeft, CX, CY, Size, PenColor); Exit; end;
      ikChevronDown:    begin DrawPremiumGlyph(G, pgChevronDown, CX, CY, Size, PenColor); Exit; end;
      ikSettings:       begin DrawPremiumGlyph(G, pgSettings2, CX, CY, Size, PenColor); Exit; end;
      ikClose:          begin DrawPremiumGlyph(G, pgX, CX, CY, Size, PenColor); Exit; end;
      ikMaximize:       begin DrawPremiumGlyph(G, pgSquare, CX, CY, Size, PenColor); Exit; end;
      ikRestore:        begin DrawPremiumGlyph(G, pgMinimize2, CX, CY, Size, PenColor); Exit; end;
      ikMinimize:       begin DrawPremiumGlyph(G, pgMinus, CX, CY, Size, PenColor); Exit; end;
      ikVolume:         begin DrawPremiumGlyph(G, pgVolume2, CX, CY, Size, PenColor); Exit; end;
      ikEqualizer:      begin DrawPremiumGlyph(G, pgSlidersHorizontal, CX, CY, Size, PenColor); Exit; end;
      ikMenu:           begin DrawPremiumGlyph(G, pgMenu, CX, CY, Size, PenColor); Exit; end;
    end;
  end;
  R := Size * 0.45;
  var StrokeScale := IconStrokeScale;
  if StrokeScale <= 0 then StrokeScale := 1;
  P := TGPPen.Create(PenColor, Size / 12 * StrokeScale);
  B := TGPSolidBrush.Create(FillColor);
  try
    P.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
    P.SetLineJoin(LineJoinRound);

    case Kind of
      ikHome:
      begin
        G.DrawLine(P, CX-R, CY, CX, CY-R);
        G.DrawLine(P, CX, CY-R, CX+R, CY);
        G.DrawRectangle(P, CX-R*0.72, CY, R*1.44, R*0.88);
      end;
      ikChevronRight, ikChevronLeft, ikChevronDown:
      begin
        P.SetStartCap(LineCapRound);
        P.SetEndCap(LineCapRound);
        P.SetLineJoin(LineJoinRound);
        if Kind = ikChevronDown then
        begin
          G.DrawLine(P, CX - R * 0.65, CY - R * 0.3, CX, CY + R * 0.3);
          G.DrawLine(P, CX, CY + R * 0.3, CX + R * 0.65, CY - R * 0.3);
        end
        else
        begin
          var Direction := 1;
          if Kind = ikChevronLeft then Direction := -1;
          G.DrawLine(P, CX - Direction * R * 0.28, CY - R * 0.60,
            CX + Direction * R * 0.28, CY);
          G.DrawLine(P, CX + Direction * R * 0.28, CY,
            CX - Direction * R * 0.28, CY + R * 0.60);
        end;
      end;

      ikHeart:
      begin
        var Heart := TGPGraphicsPath.Create;
        try
          Heart.AddBezier(CX, CY - R * 0.36, CX - R * 0.62, CY - R * 1.25,
            CX - R * 1.7, CY - R * 0.15, CX, CY + R * 0.86);
          Heart.AddBezier(CX, CY + R * 0.86, CX + R * 1.7, CY - R * 0.15,
            CX + R * 0.62, CY - R * 1.25, CX, CY - R * 0.36);
          Heart.CloseFigure;
          G.DrawPath(P, Heart);
        finally
          Heart.Free;
        end;
      end;

      ikLiveBroadcast:
      begin
        G.FillEllipse(B, CX - R * 0.19, CY - R * 0.19, R * 0.38, R * 0.38);
        for var Ring := 1 to 2 do
        begin
          var Radius := R * (0.24 + Ring * 0.38);
          G.DrawArc(P, CX - Radius, CY - Radius, Radius * 2, Radius * 2, 133, 94);
          G.DrawArc(P, CX - Radius, CY - Radius, Radius * 2, Radius * 2, -47, 94);
        end;
      end;

      ikTV:
      begin
        G.DrawRectangle(P, CX-R, CY-R*0.72, R*2, R*1.35);
        G.DrawLine(P, CX-R*0.45, CY+R, CX+R*0.45, CY+R);
        G.DrawLine(P, CX, CY+R*0.63, CX, CY+R);
      end;
      ikFilm, ikSeries:
      begin
        G.DrawRectangle(P, CX-R, CY-R*0.6, R*2, R*1.45);
        G.DrawLine(P, CX-R, CY-R*0.1, CX+R, CY-R*0.1);
        if Kind = ikSeries then
          G.DrawLine(P, CX-R*0.65, CY-R, CX+R*0.65, CY-R)
        else
          G.DrawLine(P, CX-R, CY-R*0.6, CX+R*0.8, CY-R);
      end;
      ikGrid:
        for var Y := 0 to 1 do
          for var X := 0 to 1 do
            G.DrawRectangle(P, CX-R+X*R*1.15, CY-R+Y*R*1.15, R*0.75, R*0.75);
      ikStar, ikStarFilled:
      begin
        var Star: array[0..9] of TGPPointF;
        for var I := 0 to High(Star) do
        begin
          var Angle := I * Pi / 5 - Pi / 2;
          var Radius := R;
          if Odd(I) then Radius := Radius * 0.44;
          Star[I].X := CX + Cos(Angle) * Radius;
          Star[I].Y := CY + Sin(Angle) * Radius;
        end;
        if Kind = ikStarFilled then G.FillPolygon(B, PGPPointF(@Star[0]), Length(Star))
        else G.DrawPolygon(P, PGPPointF(@Star[0]), Length(Star));
      end;
      ikProfile:
      begin
        G.DrawEllipse(P, CX - R * 0.31, CY - R * 0.77, R * 0.62, R * 0.62);
        G.DrawArc(P, CX - R * 0.69, CY + R * 0.06, R * 1.38, R * 1.09, 181, 178);
      end;

      ikReturnToPlayer:
      begin
        G.DrawRectangle(P, CX - R * 0.84, CY - R * 0.62, R * 1.68, R * 1.24);
        G.FillRectangle(B, CX - R * 0.54, CY - R * 0.10, R * 0.61, R * 0.47);
        G.DrawLine(P, CX + R * 0.20, CY + R * 0.20, CX + R * 0.55, CY - R * 0.23);
      end;

      ikStep:
      begin
        // Step frame: vertical bar + right arrow
        G.DrawLine(P, CX - R * 0.7, CY - R * 0.8, CX - R * 0.7, CY + R * 0.8);
        Points[0].X := CX - R * 0.3;
        Points[0].Y := CY - R * 0.8;
        Points[1].X := CX + R * 0.8;
        Points[1].Y := CY;
        Points[2].X := CX - R * 0.3;
        Points[2].Y := CY + R * 0.8;
        G.FillPolygon(B, PGPPointF(@Points[0]), 3);
      end;
    end;
  finally
    B.Free;
    P.Free;
  end;
end;

procedure TModernVectorButton.SetCaptionPointSize(const Value: Single);
begin
  if FCaptionPointSize = Value then Exit;
  FCaptionPointSize := Value;
  Invalidate;
end;

procedure TModernVectorButton.SetNavigationAuxHover(Value: Boolean);
begin
  if FNavigationAuxHover = Value then Exit;
  FNavigationAuxHover := Value;
  Invalidate;
end;

procedure TModernVectorButton.Paint;
var
  R: TRect;
  G: TGPGraphics;
  Path: TGPGraphicsPath;
  Brush: TGPSolidBrush;
  Pen: TGPPen;
  BgColor, PenColor, IconColor: TGPColor;
  CX, CY, IconSize: Single;
  FontFamily: TGPFontFamily;
  FontObj: TGPFont;
  StringFormat: TGPStringFormat;
  LayoutRect: TGPRectF;
  DispText: string;
begin
  R := ClientRect;



  PenColor := MakeColor(0, 0, 0, 0);
  IconColor := MakeGDIColor(DP_COLOR_TEXT);
  if not Enabled then IconColor := MakeGDIColor(DP_COLOR_SCROLL);
  if FIsAccent and Enabled then
  begin
    BgColor := MakeGDIColor(ButtonFill(True, FHoverAmount, FPressAmount));
    IconColor := MakeGDIColor(DP_COLOR_BG);
  end
  else if FIsActive then
  begin
    BgColor := MakeGDIColor(SelectedFill(MotionCurve(FHoverAmount) + FPressAmount));
    IconColor := MakeGDIColor(DP_COLOR_ACCENT);
  end
  else if FNavigationAuxHover then BgColor := MakeGDIColor(DP_COLOR_HOVER)
  else BgColor := MakeGDIColor(MixColor(DP_COLOR_HOVER, DP_COLOR_TEXT, 0.07 * MotionCurve(FPressAmount)),
    Round(255 * Max(FHoverAmount, FPressAmount)));

  if FTile and not FIsAccent then
  begin
    BgColor := MakeGDIColor(MixColor(DP_COLOR_SURFACE, DP_COLOR_TEXT, 0.085 + 0.06 * MotionCurve(FHoverAmount) + 0.06 * FPressAmount));
    if FIsActive then BgColor := MakeGDIColor(MixColor(DP_COLOR_SURFACE, DP_COLOR_TEXT, 0.18 + 0.06 * MotionCurve(FHoverAmount)));
    if FSoftAccent then
    begin
      BgColor := MakeGDIColor(MixColor(DP_COLOR_SURFACE, DP_COLOR_ACCENT, 0.15 + 0.12 * MotionCurve(FHoverAmount) + 0.06 * FPressAmount));
      if Enabled then IconColor := MakeGDIColor(DP_COLOR_ACCENT);
    end;
  end;

  if FDockButton then
  begin
    var Near := MotionCurve(FHoverAmount);
    var Filled := FIsAccent and (DockLook.Play <> dpPlain);
    if FIsAccent and Enabled and (DockLook.Play <> dpFilled) then
    begin
      IconColor := MakeGDIColor(DP_COLOR_ACCENT);
      case DockLook.Play of
        dpTinted: BgColor := MakeGDIColor(DP_COLOR_ACCENT, Round(50 + 34 * Near + 20 * FPressAmount));
        dpOutlined:
          begin
            BgColor := MakeGDIColor(DP_COLOR_ACCENT, Round(44 * Near + 20 * FPressAmount));
            PenColor := MakeGDIColor(DP_COLOR_ACCENT);
          end;
      else IconColor := MakeGDIColor(DP_COLOR_TEXT);
      end;
    end;
    if not Filled then
    begin
      if FIsAccent then BgColor := MakeGDIColor(DP_COLOR_HOVER, Round(255 * Near));
      case DockLook.Back of
        dbAlways: BgColor := MakeGDIColor(DP_COLOR_TEXT, Round(20 + 24 * Near + 12 * FPressAmount));
        dbNone: BgColor := 0;
      end;
      if FIsActive and (DockLook.Back = dbAlways) then
        BgColor := MakeGDIColor(DP_COLOR_ACCENT, Round(52 + 26 * Near));
      if DockLook.Frame then
        if FIsActive then PenColor := MakeGDIColor(DP_COLOR_ACCENT, Round(120 + 60 * Near))
        else PenColor := MakeGDIColor(DP_COLOR_TEXT, Round(48 + 50 * Near));
      if Enabled and not FIsActive then
        if DockLook.AccentIcons then IconColor := MakeGDIColor(DP_COLOR_ACCENT)
        else if DockLook.Back = dbNone then IconColor := MakeGDIColor(MixColor(DP_COLOR_TEXT, DP_COLOR_ACCENT, Near));
    end;
  end;

  // Muted is off, not selected: no accent colour.
  if (FIconKind = ikMute) and FIsActive and not FOverlayIcon then
  begin
    IconColor := MakeGDIColor(DP_COLOR_MUTED);
    if FDockButton and (DockLook.Back = dbAlways) then
      BgColor := MakeGDIColor(DP_COLOR_TEXT, Round(20 + 24 * MotionCurve(FHoverAmount) + 12 * FPressAmount))
    else if FTile then BgColor := MakeGDIColor(MixColor(DP_COLOR_SURFACE, DP_COLOR_TEXT, 0.07 + 0.1 * MotionCurve(FHoverAmount)))
    else BgColor := MakeGDIColor(DP_COLOR_HOVER, Round(255 * Max(FHoverAmount, FPressAmount)));
    if FDockButton and (DockLook.Back = dbNone) then BgColor := 0;
    if FDockButton and DockLook.Frame then
      PenColor := MakeGDIColor(DP_COLOR_TEXT, Round(48 + 50 * MotionCurve(FHoverAmount)));
  end;

  // Every close button turns red under the pointer, as Windows users expect.
  if (FIconKind = ikClose) and Enabled and not FIsAccent and not FOverlayIcon then
  begin
    var Lit := MotionCurve(Max(FHoverAmount, FPressAmount)) *
      (CloseButtonHover + (CloseButtonPress - CloseButtonHover) * FPressAmount);
    if FTile then BgColor := MakeGDIColor(MixColor(MixColor(DP_COLOR_SURFACE, DP_COLOR_TEXT, 0.07), CloseButtonRed, Lit))
    else BgColor := MakeGDIColor(CloseButtonRed, Round(255 * Lit));
  end;

  if FSubtleBadge then
  begin
    BgColor := MakeGDIColor(DP_COLOR_TEXT, 20);
    PenColor := MakeGDIColor(DP_COLOR_TEXT, 28);
    IconColor := MakeGDIColor(DP_COLOR_TEXT);
  end;

  if FNavigationArrow then
  begin
    var Neutral := RGB(71, 71, 71);
    if PlayerLightTheme then Neutral := RGB(199, 205, 211);
    IconColor := MakeGDIColor(DP_COLOR_MUTED);
    var Alpha := Round(158 * FHoverAmount);
    if FIsActive then Alpha := Max(Alpha, 92);
    if FIsPressed then Alpha := 242;
    if FIsPressed or FIsActive or FIsHovered then IconColor := MakeGDIColor(DP_COLOR_TEXT);
    BgColor := MakeGDIColor(TColor(Neutral), Alpha);
  end;

  if FOverlayIcon then
  begin
    // Floating-player overlay: the player's vector icons in white on the video,
    // with a dark round backdrop only while hovered or pressed (no tint).
    PenColor := MakeColor(0, 0, 0, 0);
    IconColor := MakeColor(255, 255, 255, 255);
    if FIsPressed then BgColor := MakeGDIColor($00383838)
    else if FIsHovered then BgColor := MakeGDIColor($00262626)
    else BgColor := MakeColor(0, 0, 0, 0);
  end;

  // 3. High-Quality Anti-Aliased GDI+ Vector Drawing
  G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHighQuality);

    if FHaloRoom > 0 then
    begin
      // The play disc: a soft halo and a slightly larger disc under the pointer.
      var U: Single := CurrentPPI / 96;
      var Glow := MotionCurve(FHoverAmount);
      if not Enabled then Glow := 0;
      var Disc := (Min(Width, Height) / 2 - FHaloRoom - 2 + 1.2 * U * Glow) * (1 - 0.08 * MotionCurve(FPressAmount));
      var Corner: Single := Disc;
      if FDockButton then
        case DockLook.Shape of
          dhRounded: Corner := 13 * U;
          dhSquare: Corner := 4 * U;
        end;
      if FDockButton and (DockLook.Play <> dpFilled) then Glow := 0;
      Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT, Round(52 * Glow)));
      try
        var Halo := Disc + 4 * U * Glow;
        Path := CreateRoundRectPath(Width / 2 - Halo, Height / 2 - Halo, 2 * Halo, 2 * Halo, Corner + Halo - Disc);
        try if FIsAccent then G.FillPath(Brush, Path); finally Path.Free; end;
        Brush.SetColor(BgColor);
        Path := CreateRoundRectPath(Width / 2 - Disc, Height / 2 - Disc, 2 * Disc, 2 * Disc, Corner);
        try
          G.FillPath(Brush, Path);
          if GetAlpha(PenColor) > 0 then
          begin
            Pen := TGPPen.Create(PenColor, 1.4 * U);
            try G.DrawPath(Pen, Path); finally Pen.Free; end;
          end;
        finally Path.Free; end;
      finally Brush.Free; end;
    end
    else if FIsCircular or FOverlayIcon then
    begin
      // Perfectly round button (e.g. large center Play button)
      Brush := TGPSolidBrush.Create(BgColor);
      try
        G.FillEllipse(Brush, 2, 2, Width - 4, Height - 4);
      finally
        Brush.Free;
      end;

      Pen := TGPPen.Create(PenColor, 1.5);
      try
        G.DrawEllipse(Pen, 2, 2, Width - 4, Height - 4);
      finally
        Pen.Free;
      end;
    end
    else
    begin
      // Curved pill rectangle
      if (GetAlpha(BgColor) > 0) or (GetAlpha(PenColor) > 0) then
      begin
        var Radius := FCornerRadius;
        if FDockButton then
          case DockLook.Shape of
            dhCircle: Radius := Height;
            dhRounded: Radius := 10;
            dhSquare: Radius := 3;
          end;
        Path := CreateRoundRectPath(1, 1, Width - 2, Height - 2, Radius * CurrentPPI / 96);
        try
          if GetAlpha(BgColor) > 0 then
          begin
            Brush := TGPSolidBrush.Create(BgColor);
            try
              G.FillPath(Brush, Path);
            finally
              Brush.Free;
            end;
          end;

          if GetAlpha(PenColor) > 0 then
          begin
            Pen := TGPPen.Create(PenColor, 1.0);
            try
              G.DrawPath(Pen, Path);
            finally
              Pen.Free;
            end;
          end;
        finally
          Path.Free;
        end;
      end;
    end;

    // 4. Draw Vector Icon
    CX := Width * 0.5;
    CY := Height * 0.5;
    IconSize := (Min(Width, Height) - 2 * FHaloRoom) * 0.56;

    var ShowNavigationText := FNavigationRow and (Width >= MulDiv(94, CurrentPPI, 96));
    if FNavigationRow then
    begin
      var IconInset := MulDiv(29, CurrentPPI, 96);
      CX := IconInset;
      if BiDiMode <> bdLeftToRight then CX := Width - IconInset;
      if not ShowNavigationText then CX := Width / 2;
      IconSize := MulDiv(19, CurrentPPI, 96);
      if FIsActive then
      begin
        var MarkerWidth := MulDiv(3, CurrentPPI, 96);
        var MarkerX := MulDiv(4, CurrentPPI, 96);
        if BiDiMode <> bdLeftToRight then MarkerX := Width - MarkerX - MarkerWidth;
        var MarkerY := CY - MulDiv(9, CurrentPPI, 96);
        var MarkerHeight := MulDiv(18, CurrentPPI, 96);
        if not ShowNavigationText then
        begin
          MarkerWidth := MulDiv(12, CurrentPPI, 96);
          MarkerHeight := MulDiv(2, CurrentPPI, 96);
          MarkerX := (Width - MarkerWidth) div 2;
          MarkerY := Height - MulDiv(6, CurrentPPI, 96);
        end;
        var Marker := CreateRoundRectPath(MarkerX, MarkerY,
          MarkerWidth, MarkerHeight, Min(MarkerWidth, MarkerHeight) / 2);
        Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT));
        try G.FillPath(Brush, Marker); finally Brush.Free; Marker.Free; end;
      end;
    end;
    var DrawKind := FIconKind;
    if FNavigationArrow then
    begin
      IconSize := MulDiv(12, CurrentPPI, 96);
      if FIsActive then DrawKind := ikChevronDown;
    end;
    if not FNavigationRow and (FIconKind <> ikNone) then IconSize := IconSize * (1 - 0.12 * MotionCurve(FPressAmount));
    if FSwapAmount < 1 then
      if FSwapAmount < 0.4 then
      begin
        DrawKind := FOldIcon;
        IconSize := IconSize * (1 - 1.75 * FSwapAmount);
      end
      else IconSize := IconSize * (0.3 + 0.7 * MotionCurve((FSwapAmount - 0.4) / 0.6));
    if FDockButton then
    begin
      DrawingIcons := DockLook.Icons;
      IconSize := IconSize * DockIconScale[EnsureRange(DockLook.IconSize, 0, 2)];
    end;
    try
      if DrawKind <> ikNone then
        DrawVectorIcon(G, DrawKind, CX, CY, IconSize, IconColor, IconColor);
    finally DrawingIcons := diModern; end;

    // 5. Render Optional Text / Badge with ClearType (e.g. "10s", "1.0x", "Media", "Playback")
    if ShowNavigationText or (FBadgeText <> '') or ((FIconKind = ikNone) and (Caption <> '')) then
    begin
      DispText := FBadgeText;
      if DispText = '' then DispText := Caption;


      FontFamily := PlayerFontFamily;
      try
        var PointSize: Single := 9.0;
        var TextStyle := FontStyleRegular;
        if FIsAccent then
        begin
          PointSize := 9.5;
          TextStyle := FontStyleBold;
        end;
        if FCaptionPointSize > 0 then PointSize := FCaptionPointSize;
        FontObj := TGPFont.Create(FontFamily, PointSize, TextStyle, UnitPoint);
        try
          StringFormat := TGPStringFormat.Create;
          try
            StringFormat.SetAlignment(StringAlignmentCenter);
            StringFormat.SetLineAlignment(StringAlignmentCenter);
            var TextColor := IconColor;
            if ShowNavigationText then
            begin
              var LogicalWidth := MulDiv(Width, 96, CurrentPPI);
              var Opacity := EnsureRange((LogicalWidth - 94) / 76, 0.0, 1.0);
              TextColor := (IconColor and $00FFFFFF) or (Cardinal(Round(255 * Opacity)) shl 24);
            end;
            Brush := TGPSolidBrush.Create(TextColor);
            try
              G.SetTextRenderingHint(TextRenderingHintClearTypeGridFit);
              LayoutRect.X := 0;
              LayoutRect.Y := 0;
              LayoutRect.Width := Width;
              LayoutRect.Height := Height;
              if FCaptionPointSize > 0 then
              begin
                LayoutRect.X := MulDiv(7, CurrentPPI, 96);
                LayoutRect.Width := Max(1, Width - 2 * LayoutRect.X);
                StringFormat.SetFormatFlags(StringFormatFlagsNoWrap);
                StringFormat.SetTrimming(StringTrimmingEllipsisCharacter);
              end;
              if ShowNavigationText then
              begin
                var Offset := MulDiv(55, CurrentPPI, 96);
                var TextPadding := MulDiv(8, CurrentPPI, 96);
                if FNavigationHasArrow then Inc(TextPadding, MulDiv(28, CurrentPPI, 96));
                LayoutRect.X := Offset;
                LayoutRect.Width := Max(1, Width - Offset - TextPadding);
                StringFormat.SetAlignment(StringAlignmentNear);
                var Flags := StringFormatFlagsNoWrap;
                if BiDiMode <> bdLeftToRight then
                begin
                  LayoutRect.X := TextPadding;
                  Flags := Flags or StringFormatFlagsDirectionRightToLeft;
                end;
                StringFormat.SetFormatFlags(Flags);
                StringFormat.SetTrimming(StringTrimmingEllipsisCharacter);
              end;
              G.DrawString(PWideChar(DispText), Length(DispText), FontObj, LayoutRect, StringFormat, Brush);
            finally
              Brush.Free;
            end;
          finally
            StringFormat.Free;
          end;
        finally
          FontObj.Free;
        end;
      finally
        FontFamily.Free;
      end;
    end;

  finally
    G.Free;
  end;
end;

{ TModernSeekBar }

constructor TModernSeekBar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FTextColour := clWhite;
  FTrackColour := clGray;
  FFontName := 'Segoe UI';
  ControlStyle := [csCaptureMouse, csClickEvents];
  FPosition := 0.0;
  FBuffered := 0.0;
  FIsDragging := False;
  FIsHovered := False;
  FHoverPos := 0.0;
  Cursor := crHandPoint;
  Height := 24;
  Width := 400;
end;

procedure TModernSeekBar.CMMouseEnter(var Msg: TMessage);
begin
  if Assigned(FLeaveCheck) then FLeaveCheck.Enabled := False;
  FIsHovered := True;
  StartHoverEase;
  Invalidate;
end;

procedure TModernSeekBar.StartHoverEase;
begin
  if FEase = nil then
  begin
    FEase := TTimer.Create(Self);
    FEase.Enabled := False;
    FEase.Interval := 15;
    FEase.OnTimer := EaseTick;
  end;
  if not FEase.Enabled then FEaseAt := MotionClock;
  FEase.Enabled := True;
end;

// A small step is drawn at once; a jump (stop, another place) glides there.
procedure TModernSeekBar.MoveShown(OldPosition: Single; Limit: Double);
begin
  var Pixels := Abs(FPosition - OldPosition) * Width;
  if (Parent = nil) or not Parent.Showing or (csDestroying in ComponentState) then FGliding := False
  else if Pixels > MulDiv(4, CurrentPPI, 96) then
  begin
    FGlideFrom := FShown; FGlideAt := MotionClock;
    FGlideMs := Min(Limit, 320 + 380 * Abs(FPosition - FShown));
    FGliding := True;
    StartHoverEase;
  end;
  if not FGliding then FShown := FPosition;
end;

procedure TModernSeekBar.EaseTick(Sender: TObject);
begin
  var Now := MotionClock;
  var Elapsed := EnsureRange(Now - FEaseAt, 1, 100);
  FEaseAt := Now;
  var Over := FIsHovered or FIsDragging;
  if Over then MoveToward(FHoverAmount, 1, 110, Elapsed) else MoveToward(FHoverAmount, 0, 190, Elapsed);
  if FGliding then
  begin
    var Part := Min(1.0, (Now - FGlideAt) / FGlideMs);
    FShown := FGlideFrom + (FPosition - FGlideFrom) * MotionCurve(Part);
    if Part >= 1 then begin FGliding := False; FShown := FPosition; end;
    if Assigned(FOnMoved) then FOnMoved(Self);
  end;
  FEase.Enabled := FGliding or (FHoverAmount <> Ord(Over));
  Invalidate;
end;

function TModernSeekBar.CursorOverBar: Boolean;
var Pt: TPoint;
begin
  Result := Enabled and Visible and (Parent<>nil) and Parent.Showing and GetCursorPos(Pt) and
    PtInRect(ClientRect, ScreenToClient(Pt));
end;

procedure TModernSeekBar.ConfirmMouseLeave(Sender: TObject);
begin
  if CursorOverBar then Exit;
  if Assigned(FLeaveCheck) then FLeaveCheck.Enabled := False;
  FIsHovered := False;
  StartHoverEase;
  Invalidate;
  if Assigned(FOnLeave) then FOnLeave(Self);
end;

procedure TModernSeekBar.CMMouseLeave(var Msg: TMessage);
begin
  if not CursorOverBar then
  begin
    ConfirmMouseLeave(nil);
    Exit;
  end;
  // VCL can clear its hover target while a non-activating popup is shown.
  // Keep tracking the actual pointer until VCL re-enters or it leaves the bar.
  if FLeaveCheck=nil then
  begin
    FLeaveCheck := TTimer.Create(Self);
    FLeaveCheck.Enabled := False;
    FLeaveCheck.Interval := 50;
    FLeaveCheck.OnTimer := ConfirmMouseLeave;
  end;
  FLeaveCheck.Enabled := True;
end;

function TModernSeekBar.PosFromX(X: Integer): Single;
var
  TrackW: Single;
begin
  TrackW := Width - 2 * MulDiv(10, CurrentPPI, 96);
  if TrackW <= 0 then
    Result := 0
  else
  begin
    Result := (X - MulDiv(10, CurrentPPI, 96)) / TrackW;
    if Result < 0 then Result := 0;
    if Result > 1 then Result := 1;
  end;
end;

procedure TModernSeekBar.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then
  begin
    FIsDragging := True;
    FDragSeekX := X;
    var Old := FPosition;
    FPosition := PosFromX(X);
    MoveShown(Old, 150); // quick, the hand is already there
    Invalidate;
    if Assigned(FOnSeek) then
      FOnSeek(Self, FPosition);
  end;
end;

procedure TModernSeekBar.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  FHoverPos := PosFromX(X);
  // Windows also sends WM_MOUSEMOVE without movement (e.g. when the preview
  // card appears); re-seeking to the same point would replay the same audio.
  if FIsDragging and (X <> FDragSeekX) then
  begin
    FDragSeekX := X;
    FPosition := FHoverPos;
    if not FGliding then FShown := FPosition;
    Invalidate;
    if Assigned(FOnSeek) then
      FOnSeek(Self, FPosition);
  end
  else
    Invalidate;

  if Assigned(FOnHover) then
    FOnHover(Self, FHoverPos, ClientToScreen(Point(X, Y)));
end;

procedure TModernSeekBar.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then
  begin
    FIsDragging := False;
    FPosition := PosFromX(X);
    if not FGliding then FShown := FPosition;
    StartHoverEase;
    Invalidate;
    if Assigned(FOnSeek) then
      FOnSeek(Self, FPosition);
  end;
end;


procedure TModernSeekBar.HandleMouseWheel(WheelDelta: Integer);
var
  Step, NewPos: Single;
begin
  if not Enabled then Exit;
  if FTotalTimeMs > 0 then Step := 5000.0 / FTotalTimeMs else Step := 0.01;
  if WheelDelta < 0 then Step := -Step;
  NewPos := FPosition + Step;
  if NewPos < 0.0 then NewPos := 0.0;
  if NewPos > 1.0 then NewPos := 1.0;
  SetPosition(NewPos);
  if Assigned(FOnSeek) then FOnSeek(Self, FPosition);
end;

procedure TModernSeekBar.SetPosition(const Value: Single);
var
  Clamped: Single;
begin
  Clamped := Value;
  if Clamped < 0.0 then Clamped := 0.0;
  if Clamped > 1.0 then Clamped := 1.0;
  if (Abs(FPosition - Clamped) > 0.0005) or ((Clamped = 0) and (FPosition <> 0)) then
  begin
    var Old := FPosition;
    FPosition := Clamped;
    MoveShown(Old, 680);
    Invalidate;
  end;
  if Assigned(FOnMoved) then FOnMoved(Self);
end;

procedure TModernSeekBar.SetBuffered(const Value: Single);
begin
  if Abs(FBuffered - Value) > 0.01 then
  begin
    FBuffered := Value;
    Invalidate;
  end;
end;

procedure TModernSeekBar.SetMarkers(const Value: TArray<Single>);
begin
  if (Length(Value) = 0) and (Length(FMarkers) = 0) then Exit;
  FMarkers := Copy(Value);
  Invalidate;
end;

procedure TModernSeekBar.SetDockStyle(Value: TDockStyle);
begin
  if FDockStyle = Value then Exit;
  FDockStyle := Value;
  Invalidate;
end;

procedure TModernSeekBar.Paint;
begin
  if FDockStyle <> dsClassic then
  begin
    var Info: TDockSeekInfo;
    Info.Position := FShown; Info.Buffered := FBuffered; Info.TotalMs := FTotalTimeMs;
    Info.Markers := FMarkers; Info.Names := FChapterNames;
    Info.Hover := FHoverAmount; Info.Dimmed := not (Enabled or FGliding);
    Info.PPI := CurrentPPI; Info.RightToLeft := FRightToLeft;
    Info.Track := FTrackColour; Info.Text := FTextColour; Info.FontName := FFontName;
    PaintDockSeek(Canvas, Width, Height, FDockStyle, Info);
    Exit;
  end;
  PaintMediaSlider(Canvas.Handle, ClientRect, FShown, FBuffered, -1, False,
    FIsHovered or FIsDragging, Enabled or FGliding, CurrentPPI, 0, FHoverAmount);
  if Length(FMarkers) = 0 then Exit;
  var Scale := CurrentPPI / 96;
  var Padding := Round(10 * Scale);
  var Track := Width - Padding * 2;
  if Track <= 0 then Exit;
  var G := TGPGraphics.Create(Canvas.Handle);
  var Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_TEXT, 170)); // theme text colour: visible in light and dark
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    var MidY := Height / 2;
    var KnobX := Padding + Track * EnsureRange(FShown, 0.0, 1.0);
    for var M in FMarkers do
    begin
      if (M <= 0.002) or (M >= 0.998) then Continue;
      var X := Padding + Track * M;
      if Abs(X - KnobX) < 7 * Scale then Continue; // never draw over the knob
      G.FillRectangle(Brush, X - Scale, MidY - 4 * Scale, 2 * Scale, 8 * Scale);
    end;
  finally Brush.Free; G.Free; end;
end;

{ TModernVolumeSlider }

constructor TModernVolumeSlider.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := [csCaptureMouse, csClickEvents];
  FVolume := 100;
  FShown := 100;
  FIsDragging := False;
  FIsHovered := False;
  Cursor := crHandPoint;
  Height := 24;
  Width := 90;
end;

procedure TModernVolumeSlider.CMMouseEnter(var Msg: TMessage);
begin
  FIsHovered := True;
  Animate;
  Invalidate;
end;

procedure TModernVolumeSlider.CMMouseLeave(var Msg: TMessage);
begin
  FIsHovered := False;
  Animate;
  Invalidate;
end;

function TModernVolumeSlider.VolFromX(X: Integer): Integer;
var
  TrackW: Single;
  Ratio: Single;
begin
  TrackW := Width - 2 * MulDiv(10, CurrentPPI, 96);
  if FVertical then
  begin
    TrackW := Height - 2 * MulDiv(10, CurrentPPI, 96);
    X := Height - X;
  end;
  if TrackW <= 0 then
    Result := 0
  else
  begin
    Ratio := (X - MulDiv(10, CurrentPPI, 96)) / TrackW;
    if Ratio < 0 then Ratio := 0;
    if Ratio > 1 then Ratio := 1;
    Result := Round(Ratio * 200);
  end;
end;

procedure TModernVolumeSlider.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then
  begin
    FIsDragging := True;
    if FVertical then ChangeFromPointer(Y) else ChangeFromPointer(X);
  end;
end;

procedure TModernVolumeSlider.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FIsDragging then
    if FVertical then ChangeFromPointer(Y) else ChangeFromPointer(X);
end;

procedure TModernVolumeSlider.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then
  begin
    FIsDragging := False;
    Animate;
    if FVertical then ChangeFromPointer(Y) else ChangeFromPointer(X);
  end;
end;


procedure TModernVolumeSlider.HandleMouseWheel(WheelDelta: Integer);
var
  Previous: Integer;
begin
  if not Enabled then Exit;
  Previous := FVolume;
  if FMuted then begin Previous := -1; Muted := False; end;
  SetVolume(FVolume + Round(WheelDelta / WHEEL_DELTA * 5));
  if (FVolume <> Previous) and Assigned(FOnVolumeChange) then FOnVolumeChange(Self, FVolume);
end;

procedure TModernVolumeSlider.ChangeFromPointer(X: Integer);
var
  Value: Integer;
begin
  Value := VolFromX(X);
  if (Value = FVolume) and not FMuted then Exit;
  Muted := False;
  SetVolume(Value);
  if Assigned(FOnVolumeChange) then FOnVolumeChange(Self, FVolume);
end;

procedure TModernVolumeSlider.SetVolume(const Value: Integer);
var
  Clamped: Integer;
begin
  Clamped := Value;
  if Clamped < 0 then Clamped := 0;
  if Clamped > 200 then Clamped := 200;
  if FVolume <> Clamped then
  begin
    FVolume := Clamped;
    Animate;
    Invalidate;
  end;
end;

procedure TModernVolumeSlider.SetMuted(Value: Boolean);
begin
  if FMuted = Value then Exit;
  FMuted := Value;
  Animate;
end;

procedure TModernVolumeSlider.Animate;
begin
  if (Parent = nil) or not Parent.Showing or (csDestroying in ComponentState) then
  begin
    if FMuted then FShown := 0 else FShown := FVolume;
    Invalidate;
    Exit;
  end;
  if FEase = nil then
  begin
    FEase := TTimer.Create(Self);
    FEase.Enabled := False;
    FEase.Interval := 15;
    FEase.OnTimer := EaseTick;
  end;
  if not FEase.Enabled then FEaseAt := MotionClock;
  FEase.Enabled := True;
end;

procedure TModernVolumeSlider.EaseTick(Sender: TObject);
begin
  var Now := MotionClock;
  var Elapsed := EnsureRange(Now - FEaseAt, 1, 100);
  FEaseAt := Now;
  var Over := FIsHovered or FIsDragging;
  if Over then MoveToward(FHoverAmount, 1, 110, Elapsed) else MoveToward(FHoverAmount, 0, 190, Elapsed);
  // Closer each frame: quick under the hand, softer for a click or a mute.
  var Target: Single := FVolume;
  if FMuted then Target := 0;
  var Pace := 105;
  if FIsDragging then Pace := 28;
  FShown := Target + (FShown - Target) * Exp(-Elapsed / Pace);
  if Abs(FShown - Target) < 0.5 then FShown := Target;
  FEase.Enabled := (FShown <> Target) or (FHoverAmount <> Ord(Over));
  Invalidate;
end;

procedure TModernVolumeSlider.Paint;
begin
  if not FVertical then
  begin
    PaintMediaSlider(Canvas.Handle, ClientRect, FShown / 200, 0, -1, False,
      FIsHovered or FIsDragging, Enabled and not FMuted, CurrentPPI, Max(0,(FShown-100)/100), FHoverAmount);
    Exit;
  end;
  // Paint the horizontal slider into a buffer, then rotate it 90 degrees counter-clockwise.
  var Buf := TBitmap.Create;
  try
    Buf.PixelFormat := pf32bit;
    Buf.SetSize(Height, Width);
    var Bg: TColor := clBtnFace;
    if Parent is TCustomForm then Bg := TCustomForm(Parent).Color
    else if Parent <> nil then Bg := Parent.Brush.Color;
    Buf.Canvas.Brush.Color := Bg;
    Buf.Canvas.FillRect(Rect(0, 0, Buf.Width, Buf.Height));
    PaintMediaSlider(Buf.Canvas.Handle, Rect(0, 0, Buf.Width, Buf.Height), FShown / 200, 0, -1, False,
      FIsHovered or FIsDragging, Enabled and not FMuted, CurrentPPI, Max(0,(FShown-100)/100), FHoverAmount);
    var Pts: array[0..2] of TPoint;
    Pts[0] := Point(0, Height);          // buffer top-left    -> bottom-left
    Pts[1] := Point(0, 0);               // buffer top-right   -> top-left
    Pts[2] := Point(Width, Height);      // buffer bottom-left -> bottom-right
    PlgBlt(Canvas.Handle, Pts, Buf.Canvas.Handle, 0, 0, Buf.Width, Buf.Height, 0, 0, 0);
  finally Buf.Free; end;
end;

{ TModernCardPanel }

constructor TModernCardPanel.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := [csAcceptsControls, csCaptureMouse];
  DoubleBuffered := True;
  FCornerRadius := 14.0;
  FBorderColor := DP_COLOR_BORDER;
  FCardColor := DP_COLOR_SURFACE;
end;

procedure TModernCardPanel.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TModernCardPanel.UpdateRegion;
begin
  // Keep a rectangular HWND and antialias the painted outline.
  // A rounded GDI region clips away antialiased edge pixels.
end;

procedure TModernCardPanel.CreateWnd;
begin
  inherited;
  UpdateRegion;
end;

procedure TModernCardPanel.Resize;
begin
  inherited;
  UpdateRegion;
  Invalidate;
end;

procedure TModernCardPanel.SetCornerRadius(const Value: Single);
begin
  if FCornerRadius <> Value then
  begin
    FCornerRadius := Value;
    UpdateRegion;
    Invalidate;
  end;
end;

procedure TModernCardPanel.SetBorderColor(const Value: TColor);
begin
  if FBorderColor <> Value then
  begin
    FBorderColor := Value;
    Invalidate;
  end;
end;

procedure TModernCardPanel.SetCardColor(const Value: TColor);
begin
  if FCardColor <> Value then
  begin
    FCardColor := Value;
    Invalidate;
  end;
end;

procedure TModernCardPanel.SetFlushRight(const Value: Boolean);
begin
  if FFlushRight <> Value then
  begin
    FFlushRight := Value;
    Invalidate;
  end;
end;

procedure TModernCardPanel.SetFlushLeft(const Value: Boolean);
begin
  if FFlushLeft = Value then Exit;
  FFlushLeft := Value;
  Invalidate;
end;

procedure TModernCardPanel.Paint;
var
  G: TGPGraphics;
  Path: TGPGraphicsPath;
  Brush: TGPSolidBrush;
  Pen: TGPPen;
  D: Single;
begin
  if HelpKeyword = 'oncard' then Canvas.Brush.Color := DP_COLOR_ELEVATED
  else if Parent is TModernCardPanel then Canvas.Brush.Color := TModernCardPanel(Parent).CardColor
  else if Parent is TPanel then Canvas.Brush.Color := TPanel(Parent).Color
  else if CardParent(Parent) then Canvas.Brush.Color := DP_COLOR_ELEVATED
  else if Parent <> nil then Canvas.Brush.Color := Parent.Brush.Color
  else Canvas.Brush.Color := DP_COLOR_BG;
  Canvas.FillRect(ClientRect);
  G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHighQuality);

    Path := TGPGraphicsPath.Create;
    try
      D := FCornerRadius * 2 * CurrentPPI / 96;
      if D > Width then D := Width;
      if D > Height then D := Height;

      if D <= 0 then Path.AddRectangle(MakeRect(0, 0, Width, Height))
      else if FFlushLeft then
      begin
        Path.AddLine(0, 1, Width - 1 - D, 1);
        Path.AddArc(Width - 1 - D, 1, D, D, 270, 90);
        Path.AddArc(Width - 1 - D, Height - 1 - D, D, D, 0, 90);
        Path.AddLine(Width - 1 - D, Height - 1, 0, Height - 1);
        Path.CloseFigure;
      end
      else if FFlushRight then
      begin
        // Rounded on Left (facing video), Flush and straight on Right
        Path.AddArc(1, 1, D, D, 180, 90);
        Path.AddLine(1 + D, 1, Width, 1);
        Path.AddLine(Width, 1, Width, Height - 1);
        Path.AddLine(Width, Height - 1, 1 + D, Height - 1);
        Path.AddArc(1, Height - 1 - D, D, D, 90, 90);
        Path.CloseFigure;
      end
      else
      begin
        Path.AddArc(1, 1, D, D, 180, 90);
        Path.AddArc(Width - 1 - D, 1, D, D, 270, 90);
        Path.AddArc(Width - 1 - D, Height - 1 - D, D, D, 0, 90);
        Path.AddArc(1, Height - 1 - D, D, D, 90, 90);
        Path.CloseFigure;
      end;

      Brush := TGPSolidBrush.Create(MakeGDIColor(FCardColor));
      try
        G.FillPath(Brush, Path);
      finally
        Brush.Free;
      end;

      Pen := TGPPen.Create(MakeGDIColor(FBorderColor), 1.0);
      try
        G.DrawPath(Pen, Path);
      finally
        Pen.Free;
      end;
    finally
      Path.Free;
    end;
  finally
    G.Free;
  end;
  if Assigned(FOnDecorate) then FOnDecorate(Self, Canvas);
end;

{ TModernTitleBar }

constructor TModernTitleBar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := [csAcceptsControls, csCaptureMouse, csClickEvents, csDoubleClicks];
  DoubleBuffered := True;
  Align := alTop;
  Height := 36;
  FTitleText := 'VLC Modern';
  FIconBitmap := TBitmap.Create;
  FAppIconImage := nil;
  LoadAppIconFromResource('APP_ICON_PNG');
end;

destructor TModernTitleBar.Destroy;
begin
  if Assigned(FAppIconImage) then
    FAppIconImage.Free;
  FIconBitmap.Free;
  inherited;
end;

procedure TModernTitleBar.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TModernTitleBar.Resize;
begin
  inherited;
  Invalidate;
end;

procedure TModernTitleBar.SetIcon(AIcon: TIcon);
begin
  if (AIcon <> nil) and (not AIcon.Empty) then
  begin
    FIconBitmap.SetSize(22, 22);
    FIconBitmap.Canvas.Brush.Color := DP_COLOR_BG;
    FIconBitmap.Canvas.FillRect(Rect(0, 0, 22, 22));
    DrawIconEx(FIconBitmap.Canvas.Handle, 0, 0, AIcon.Handle, 22, 22, 0, 0, DI_NORMAL);
    Invalidate;
  end;
end;

procedure TModernTitleBar.LoadAppIconFromResource(const ResName: string);
var
  ResStream: TResourceStream;
  MemHandle: HGLOBAL;
  MemPtr: Pointer;
  Stream: IStream;
  TempBmp: TGPBitmap;
  G: TGPGraphics;
begin
  if (GCachedAppIcon <> nil) and SameText(GCachedAppIconName, ResName) then
  begin
    if Assigned(FAppIconImage) then FAppIconImage.Free;
    FAppIconImage := TGPBitmap.Create(GCachedAppIcon.GetWidth, GCachedAppIcon.GetHeight, PixelFormat32bppARGB);
    G := TGPGraphics.Create(FAppIconImage);
    try
      G.DrawImage(GCachedAppIcon, 0, 0, GCachedAppIcon.GetWidth, GCachedAppIcon.GetHeight);
    finally
      G.Free;
    end;
    Invalidate;
    Exit;
  end;
  if FindResource(HInstance, PChar(ResName), RT_RCDATA) = 0 then Exit;
  try
    ResStream := TResourceStream.Create(HInstance, ResName, RT_RCDATA);
    try
      MemHandle := GlobalAlloc(GMEM_MOVEABLE, ResStream.Size);
      if MemHandle = 0 then Exit;
      MemPtr := GlobalLock(MemHandle);
      if MemPtr <> nil then
      begin
        Move(ResStream.Memory^, MemPtr^, ResStream.Size);
        GlobalUnlock(MemHandle);
      end
      else
      begin
        GlobalFree(MemHandle);
        Exit;
      end;

      if Succeeded(CreateStreamOnHGlobal(MemHandle, True, Stream)) then
      begin
        TempBmp := TGPBitmap.Create(Stream);
        try
          if TempBmp.GetLastStatus = Ok then
          begin
            if Assigned(FAppIconImage) then
            begin
              FAppIconImage.Free;
              FAppIconImage := nil;
            end;
            // Create detached in-memory ARGB bitmap with zero stream dependencies
            FAppIconImage := TGPBitmap.Create(TempBmp.GetWidth, TempBmp.GetHeight, PixelFormat32bppARGB);
            G := TGPGraphics.Create(FAppIconImage);
            try
              G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
              G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
              G.DrawImage(TempBmp, 0, 0, TempBmp.GetWidth, TempBmp.GetHeight);
            finally
              G.Free;
            end;
            if GCachedAppIcon <> nil then GCachedAppIcon.Free;
            GCachedAppIcon := TGPBitmap.Create(FAppIconImage.GetWidth, FAppIconImage.GetHeight, PixelFormat32bppARGB);
            G := TGPGraphics.Create(GCachedAppIcon);
            try
              G.DrawImage(FAppIconImage, 0, 0, FAppIconImage.GetWidth, FAppIconImage.GetHeight);
            finally
              G.Free;
            end;
            GCachedAppIconName := ResName;
          end;
        finally
          TempBmp.Free;
          Stream := nil;
        end;
      end
      else GlobalFree(MemHandle);
    finally
      ResStream.Free;
    end;
    Invalidate;
  except
  end;
end;

procedure TModernTitleBar.LoadAppIcon(const APath: string);
var
  TempImg: TGPImage;
  G: TGPGraphics;
begin
  if FileExists(APath) then
  begin
    TempImg := TGPImage.Create(PWideChar(APath));
    try
      if TempImg.GetLastStatus = Ok then
      begin
        if Assigned(FAppIconImage) then
          FAppIconImage.Free;
        FAppIconImage := TGPBitmap.Create(TempImg.GetWidth, TempImg.GetHeight, PixelFormat32bppARGB);
        G := TGPGraphics.Create(FAppIconImage);
        try
          G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
          G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
          G.DrawImage(TempImg, 0, 0, TempImg.GetWidth, TempImg.GetHeight);
        finally
          G.Free;
        end;
      end;
    finally
      TempImg.Free;
    end;
  end
  else
    LoadAppIconFromResource('APP_ICON_PNG');
  Invalidate;
end;

procedure TModernTitleBar.SetTitleText(const Value: string);
begin
  if FTitleText <> Value then
  begin
    FTitleText := Value;
    Invalidate;
  end;
end;

procedure TModernTitleBar.WMNCHitTest(var Msg:TWMNCHitTest);
begin
  inherited;
  var Host:=GetParentForm(Self);
  if Host=nil then Exit;
  // The buttons reach the corner of the window: only a thin line around it
  // still resizes there, the rest is the button.
  var Spot:=ScreenToClient(Point(Msg.Pos.X,Msg.Pos.Y));
  var Thin:=MulDiv(2,CurrentPPI,96);
  if IsZoomed(Host.Handle) then Thin:=0;
  if (Spot.Y>=Thin) and (Spot.X>=Thin) and (Spot.X<Width-Thin) and
     (ControlAtPos(Spot,False) is TModernVectorButton) then Exit;
  var Hit:=SendMessage(Host.Handle,WM_NCHITTEST,0,MakeLParam(Msg.Pos.X,Msg.Pos.Y));
  if Hit in [HTLEFT,HTRIGHT,HTTOP,HTBOTTOM,HTTOPLEFT,HTTOPRIGHT,HTBOTTOMLEFT,HTBOTTOMRIGHT] then Msg.Result:=HTTRANSPARENT;
end;

procedure TModernTitleBar.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then
  begin
    ReleaseCapture;
    var Host:=GetParentForm(Self);
    if Host=nil then Exit;
    var Pt:=ClientToScreen(Point(X,Y));
    var Hit:=SendMessage(Host.Handle,WM_NCHITTEST,0,MakeLParam(Pt.X,Pt.Y));
    if not (Hit in [HTLEFT,HTRIGHT,HTTOP,HTBOTTOM,HTTOPLEFT,HTTOPRIGHT,HTBOTTOMLEFT,HTBOTTOMRIGHT]) then Hit:=HTCAPTION;
    SendMessage(Host.Handle, WM_NCLBUTTONDOWN, Hit, MakeLParam(Pt.X,Pt.Y));
  end;
end;

procedure TModernTitleBar.DblClick;
begin
  inherited;
  var Host:=GetParentForm(Self);
  if (Host=nil) or (Host.BorderStyle<>bsSizeable) then Exit;
  if Host.WindowState = wsMaximized then SendMessage(Host.Handle, WM_SYSCOMMAND, SC_RESTORE, 0)
  else SendMessage(Host.Handle, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
end;

procedure TModernTitleBar.Paint;
var
  G: TGPGraphics;
  GradBrush: TGPLinearGradientBrush;
  Brush: TGPSolidBrush;
  Pt1, Pt2: TGPPointF;
  FontFamily: TGPFontFamily;
  FontObj: TGPFont;
  StringFormat: TGPStringFormat;
  TitleRect: TGPRectF;
  IconRight: Single;
begin
  G := TGPGraphics.Create(Canvas.Handle);
  try
    Pt1.X := 0; Pt1.Y := 0;
    Pt2.X := Width; Pt2.Y := 0;

    // Classic Teal Header Gradient (#075078 -> #08605B)
    GradBrush := TGPLinearGradientBrush.Create(
      Pt1, Pt2,
      MakeGDIColor(DP_COLOR_BG),
      MakeGDIColor(DP_COLOR_BG)
    );
    try
      G.FillRectangle(GradBrush, 0, 0, Width, Height);
    finally
      GradBrush.Free;
    end;

    // Draw Crisp Glossy App Icon using GDI+ Bicubic Scaling
    var IconSide := MulDiv(18, CurrentPPI, 96);
    var IconGap := MulDiv(10, CurrentPPI, 96);
    IconRight := IconGap;
    var IconX := IconGap;
    if PlayerIsArabic then IconX := Width - IconGap - IconSide;
    if (FAppIconImage <> nil) and (FAppIconImage.GetLastStatus = Ok) then
    begin
      G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      G.DrawImage(FAppIconImage, IconX, (Height - IconSide) div 2, IconSide, IconSide);
      IconRight := IconGap + IconSide + MulDiv(8, CurrentPPI, 96);
    end
    else if (FIconBitmap <> nil) and (FIconBitmap.Width > 0) then
    begin
      Canvas.Draw(IconX, (Height - 22) div 2, FIconBitmap);
      IconRight := 36;
    end;

    // Draw Sharp ClearType Window Title Text
    FontFamily := PlayerFontFamily;
    try
      FontObj := TGPFont.Create(FontFamily, 10.0, FontStyleBold, UnitPoint);
      try
        StringFormat := TGPStringFormat.Create;
        try
          StringFormat.SetLineAlignment(StringAlignmentCenter);
          StringFormat.SetTrimming(StringTrimmingEllipsisCharacter);
          StringFormat.SetFormatFlags(StringFormatFlagsNoWrap);
          Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_TEXT));
          try
            G.SetTextRenderingHint(TextRenderingHintClearTypeGridFit);
            TitleRect.X := IconRight;
            TitleRect.Y := 0;
            TitleRect.Width := Width - IconRight - MulDiv(3 * (TitleButtonWidth + TitleButtonGap) + 12, CurrentPPI, 96);
            TitleRect.Height := Height;
            if PlayerIsArabic then
            begin
              TitleRect.X := Width - IconRight - TitleRect.Width;
              StringFormat.SetFormatFlags(StringFormatFlagsDirectionRightToLeft or StringFormatFlagsNoWrap);
            end;
            G.DrawString(PWideChar(FTitleText), Length(FTitleText), FontObj, TitleRect, StringFormat, Brush);
          finally
            Brush.Free;
          end;
        finally
          StringFormat.Free;
        end;
      finally
        FontObj.Free;
      end;
    finally
      FontFamily.Free;
    end;

  finally
    G.Free;
  end;
end;

{ TModernMenuStyler }

class procedure TModernMenuStyler.ApplyToItem(Item: TMenuItem);
begin
  if Item = nil then Exit;
  Item.OnMeasureItem := MeasureMenuItem;
  Item.OnAdvancedDrawItem := DrawMenuItem;
  for var I := 0 to Item.Count - 1 do ApplyToItem(Item.Items[I]);
end;

class procedure TModernMenuStyler.Apply(AMenu: TPopupMenu);
begin
  if AMenu = nil then Exit;
  AMenu.OwnerDraw := True;
  ApplyToItem(AMenu.Items);
end;

class procedure TModernMenuStyler.Apply(AMenu: TMainMenu);
begin
  if AMenu = nil then Exit;
  AMenu.OwnerDraw := True;
  ApplyToItem(AMenu.Items);
end;

class procedure TModernMenuStyler.MeasureMenuItem(Sender: TObject; ACanvas: TCanvas; var Width, Height: Integer);
var
  Item: TMenuItem;
  CapText: string;
begin
  if not (Sender is TMenuItem) then Exit;
  Item := TMenuItem(Sender);
  if Item.Caption = '-' then
  begin
    Height := 7;
    Width := 140;
  end
  else
  begin
    Height := 28;
    CapText := StripHotkey(Item.Caption);
    ACanvas.Font.Name := PlayerUIFont;
    ACanvas.Font.Size := 9;
    Width := ACanvas.TextWidth(CapText) + 75;
    if Item.ShortCut <> 0 then
      Width := Width + ACanvas.TextWidth(ShortCutToText(Item.ShortCut)) + 25;
    if Width < 170 then Width := 170;
  end;
end;

class procedure TModernMenuStyler.DrawMenuItem(Sender: TObject; ACanvas: TCanvas; ARect: TRect; State: TOwnerDrawState);
var
  Item: TMenuItem;
  G: TGPGraphics;
  Brush: TGPSolidBrush;
  Pen: TGPPen;
  Path: TGPGraphicsPath;
  CapText, ScText: string;
  TextR: TRect;
  IsSel, IsDis: Boolean;
begin
  if not (Sender is TMenuItem) then Exit;
  Item := TMenuItem(Sender);
  IsSel := odSelected in State;
  IsDis := odDisabled in State;

  G := TGPGraphics.Create(ACanvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);

    // 1. Menu background (#1D3646)
    Brush := TGPSolidBrush.Create(MakeColor(255, $1D, $36, $46));
    try
      G.FillRectangle(Brush, ARect.Left, ARect.Top, ARect.Right - ARect.Left, ARect.Bottom - ARect.Top);
    finally
      Brush.Free;
    end;

    // 2. Separator
    if Item.Caption = '-' then
    begin
      Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), 1.0);
      try
        G.DrawLine(Pen, ARect.Left + 12, ARect.Top + 3, ARect.Right - 12, ARect.Top + 3);
      finally
        Pen.Free;
      end;
      Exit;
    end;

    // 3. Selection Pill
    if IsSel and not IsDis then
    begin
      Path := TGPGraphicsPath.Create;
      try
        Path.AddArc(ARect.Left + 4, ARect.Top + 2, 8, 8, 180, 90);
        Path.AddArc(ARect.Right - 12, ARect.Top + 2, 8, 8, 270, 90);
        Path.AddArc(ARect.Right - 12, ARect.Bottom - 10, 8, 8, 0, 90);
        Path.AddArc(ARect.Left + 4, ARect.Bottom - 10, 8, 8, 90, 90);
        Path.CloseFigure;

        Brush := TGPSolidBrush.Create(MakeColor(255, $2F, $52, $68));
        try
          G.FillPath(Brush, Path);
        finally
          Brush.Free;
        end;

        Pen := TGPPen.Create(MakeColor(255, $00, $AF, $A5), 1.0);
        try
          G.DrawPath(Pen, Path);
        finally
          Pen.Free;
        end;
      finally
        Path.Free;
      end;
    end;

    // 4. Checkmark / Radio Dot
    if Item.Checked then
    begin
      Brush := TGPSolidBrush.Create(MakeColor(255, $00, $AF, $A5));
      try
        if Item.RadioItem then
          G.FillEllipse(Brush, ARect.Left + 10, ARect.Top + (ARect.Bottom - ARect.Top - 8) div 2, 8, 8)
        else
        begin
          Pen := TGPPen.Create(MakeColor(255, $00, $AF, $A5), 2.0);
          try
            G.DrawLine(Pen, ARect.Left + 9, ARect.Top + 14, ARect.Left + 13, ARect.Top + 18);
            G.DrawLine(Pen, ARect.Left + 13, ARect.Top + 18, ARect.Left + 19, ARect.Top + 10);
          finally
            Pen.Free;
          end;
        end;
      finally
        Brush.Free;
      end;
    end;
  finally
    G.Free;
  end;

  // 5. Draw Caption
  ACanvas.Brush.Style := bsClear;
  ACanvas.Font.Name := PlayerUIFont;
  ACanvas.Font.Size := 9;
  if IsDis then
    ACanvas.Font.Color := $00978663
  else
    ACanvas.Font.Color := $00FBF9F3;

  CapText := StripHotkey(Item.Caption);
  TextR := Rect(ARect.Left + 30, ARect.Top, ARect.Right - 18, ARect.Bottom);
  if Item.ShortCut <> 0 then TextR.Right := ARect.Right - 95;
  DrawTextW(ACanvas.Handle, PWideChar(CapText), Length(CapText), TextR,
    DT_LEFT or DT_VCENTER or DT_SINGLELINE);

  // 6. Draw Shortcut Text
  if Item.ShortCut <> 0 then
  begin
    ScText := ShortCutToText(Item.ShortCut);
    ACanvas.Font.Color := $00D2C7B5;
    TextR := Rect(ARect.Right - 80, ARect.Top, ARect.Right - 12, ARect.Bottom);
    DrawTextW(ACanvas.Handle, PWideChar(ScText), Length(ScText), TextR,
      DT_RIGHT or DT_VCENTER or DT_SINGLELINE);
  end;
end;

procedure PlaceTitleButton(Button: TModernVectorButton; Index, HostWidth: Integer);

  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, Button.CurrentPPI, 96); end;

begin
  var W := S(TitleButtonWidth); var H := S(TitleButtonHeight);
  var X := S(TitleButtonEdge) + Index * (W + S(TitleButtonGap));
  if not PlayerIsArabic then X := HostWidth - X - W;
  Button.CornerRadius := TitleButtonRadius;
  Button.SetBounds(X, (S(TitleBarHeight) - H) div 2, W, H);
end;

procedure EnableDwmRoundedCorners(Wnd: HWND);
type
  TDwmSetWindowAttribute = function(hwnd: HWND; dwAttribute: DWORD; pvAttribute: LPCVOID; cbAttribute: DWORD): HRESULT; stdcall;
var
  DwmDll: HMODULE;
  DwmSetWindowAttribute: TDwmSetWindowAttribute;
  CornerPref: DWORD;
  BorderClr: DWORD;
  DarkMode: BOOL;
begin
  DwmDll := LoadLibrary('dwmapi.dll');
  if DwmDll <> 0 then
  begin
    @DwmSetWindowAttribute := GetProcAddress(DwmDll, 'DwmSetWindowAttribute');
    if Assigned(DwmSetWindowAttribute) then
    begin
      DarkMode := not PlayerLightTheme;
      DwmSetWindowAttribute(Wnd, 20, @DarkMode, SizeOf(DarkMode));
      DwmSetWindowAttribute(Wnd, 19, @DarkMode, SizeOf(DarkMode));

      CornerPref := 2; // DWMWCP_ROUND (Smooth native Windows 11 rounded corners)
      DwmSetWindowAttribute(Wnd, 33, @CornerPref, SizeOf(CornerPref));
      BorderClr := ColorToRGB(DP_COLOR_BORDER); // #375263
      DwmSetWindowAttribute(Wnd, 34, @BorderClr, SizeOf(BorderClr));
    end;
    FreeLibrary(DwmDll);
  end;
end;

procedure EnableWindows11DarkMenus(AFormHandle: HWND);
begin
  // Use documented DWM attributes only; menu rendering is owned by VCL.
  if AFormHandle <> 0 then EnableDwmRoundedCorners(AFormHandle);
end;

constructor TPlayerSlider.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque, csCaptureMouse];
  DoubleBuffered := True;
  TabStop := True;
  Cursor := crHandPoint;
  FMax := 10;
  FLineSize := 1;
  FPageSize := 2;
end;

procedure TPlayerSlider.SetMin(Value: Integer);
begin
  FMin := Value;
  FMax := System.Math.Max(FMax, Value);
  SetPosition(FPosition);
  Invalidate;
end;

procedure TPlayerSlider.SetMax(Value: Integer);
begin
  FMax := Value;
  FMin := System.Math.Min(FMin, Value);
  SetPosition(FPosition);
  Invalidate;
end;

procedure TPlayerSlider.SetPosition(Value: Integer);
begin
  Value := EnsureRange(Value, FMin, FMax);
  if Value = FPosition then Exit;
  FPosition := Value;
  Invalidate;
  if not (csLoading in ComponentState) and Assigned(FOnChange) then FOnChange(Self);
end;

procedure TPlayerSlider.Paint;
var Ratio, Zero: Single;
begin
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  if CardParent(Parent) or (HelpKeyword = 'oncard') then Canvas.Brush.Color := DP_COLOR_ELEVATED;
  Canvas.FillRect(ClientRect);
  Ratio := 0;
  Zero := -1;
  if FMax > FMin then
  begin
    Ratio := (FPosition - FMin) / (FMax - FMin);
    if (FMin < 0) and (FMax > 0) then Zero := -FMin / (FMax - FMin);
  end;
  PaintMediaSlider(Canvas.Handle, ClientRect, Ratio, 0, Zero,
    FOrientation = psoVertical, FHovered or MouseCapture, Enabled, CurrentPPI);
end;

procedure TPlayerSlider.UpdateFromPointer(X, Y: Integer);
begin
  var Span := ClientWidth;
  var Offset := X;
  if FOrientation = psoVertical then
  begin
    Span := ClientHeight;
    Offset := Span - Y;
  end;
  var Padding := MulDiv(10, CurrentPPI, 96);
  Dec(Span, Padding * 2);
  if Span > 0 then Position := FMin + MulDiv(EnsureRange(Offset - Padding, 0, Span), FMax - FMin, Span);
end;

procedure TPlayerSlider.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if (Button <> mbLeft) or not Enabled then Exit;
  if CanFocus then SetFocus;
  UpdateFromPointer(X, Y);
end;

procedure TPlayerSlider.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Enabled and MouseCapture and (ssLeft in Shift) then UpdateFromPointer(X, Y);
end;

procedure TPlayerSlider.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  case Key of
    VK_LEFT, VK_DOWN: Position := FPosition - FLineSize;
    VK_RIGHT, VK_UP: Position := FPosition + FLineSize;
    VK_PRIOR: Position := FPosition + FPageSize;
    VK_NEXT: Position := FPosition - FPageSize;
    VK_HOME: Position := FMin;
    VK_END: Position := FMax;
  else Exit;
  end;
  Key := 0;
end;

function TPlayerSlider.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Result := Enabled;
  if not Result then Exit;
  Inc(FWheelDelta, WheelDelta);
  var Steps := FWheelDelta div WHEEL_DELTA;
  FWheelDelta := FWheelDelta mod WHEEL_DELTA;
  if Steps <> 0 then Position := FPosition + Steps * FLineSize;
end;

procedure TPlayerSlider.WMMouseWheel(var Msg: TWMMouseWheel);
begin
  Msg.Result := Ord(DoMouseWheel([], Msg.WheelDelta, Point(Msg.XPos, Msg.YPos)));
end;

procedure TPlayerSlider.CMEnabledChanged(var Msg: TMessage);
begin
  inherited;
  FWheelDelta := 0;
  if not Enabled then MouseCapture := False;
  Invalidate;
end;

procedure TPlayerSlider.WMPaintBackground(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TPlayerSlider.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin
  Msg.Result := DLGC_WANTARROWS;
end;

procedure TPlayerSlider.CMMouseEnter(var Msg: TMessage);
begin
  inherited;
  FHovered := True;
  Invalidate;
end;

procedure TPlayerSlider.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FHovered := False;
  Invalidate;
end;

constructor TPlayerTextButton.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := [csCaptureMouse, csClickEvents];
  DoubleBuffered := True;
  FCornerRadius := 8;
  Cursor := crHandPoint;
  Width := 96;
  Height := 32;
  Font.Name := PlayerUIFont;
  Font.Size := 9;
  Font.Color := DP_COLOR_TEXT;
  TabStop := True;
end;

procedure TPlayerTextButton.StartFade;
begin
  if FFade = nil then
  begin
    FFade := TTimer.Create(Self);
    FFade.Enabled := False;
    FFade.Interval := 12;
    FFade.OnTimer := FadeTick;
  end;
  if not FFade.Enabled then FFadeAt := MotionClock;
  FFade.Enabled := True;
end;

procedure TPlayerTextButton.FadeTick(Sender: TObject);
begin
  var Now := MotionClock;
  var Elapsed := EnsureRange(Now - FFadeAt, 1, 100);
  FFadeAt := Now;
  if FIsHovered then MoveToward(FHoverAmount, 1, 110, Elapsed) else MoveToward(FHoverAmount, 0, 190, Elapsed);
  if FIsPressed then MoveToward(FPressAmount, 1, 70, Elapsed) else MoveToward(FPressAmount, 0, 170, Elapsed);
  var More := MoveParts(Elapsed);
  FFade.Enabled := More or (FHoverAmount <> Ord(FIsHovered)) or (FPressAmount <> Ord(FIsPressed));
  Invalidate;
end;

function TPlayerTextButton.MoveParts(Elapsed: Double): Boolean;
begin
  Result := False;
end;

procedure TPlayerTextButton.SetIsAccent(const Value: Boolean);
begin
  if FIsAccent <> Value then begin FIsAccent := Value; Invalidate; end;
end;

procedure TPlayerTextButton.SetCornerRadius(const Value: Single);
begin
  if FCornerRadius <> Value then begin FCornerRadius := Value; Invalidate; end;
end;

procedure TPlayerTextButton.CMMouseEnter(var Msg: TMessage);
begin
  inherited;
  FIsHovered := True;
  StartFade;
end;

procedure TPlayerTextButton.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FIsHovered := False;
  StartFade;
end;

procedure TPlayerTextButton.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TPlayerTextButton.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then begin FIsPressed := False; StartFade; end;
end;

procedure TPlayerTextButton.Paint;
var
  R: TRect;
  ParentBgColor: TColor;
  G: TGPGraphics;
  Path: TGPGraphicsPath;
  Brush: TGPSolidBrush;
  Pen: TGPPen;
  BgColor, PenColor: TGPColor;
  Rad, D: Single;
begin
  R := ClientRect;
  ParentBgColor := ColorBehind(Self);
  Canvas.Brush.Color := ParentBgColor;
  Canvas.Brush.Style := bsSolid;
  Canvas.FillRect(R);
  PenColor := MakeGDIColor(DP_COLOR_BORDER);
  // Focus is a keyboard cue (light outline, only after keyboard use as in
  // Windows), never the hover fill: the first button of a dialog looked
  // permanently hovered.
  var KeyboardFocus := ShowsFocus(Self);
  if FIsAccent and Enabled then
  begin
    BgColor := MakeGDIColor(ButtonFill(True, FHoverAmount, FPressAmount));
    PenColor := 0;
  end
  else
  begin
    BgColor := MakeGDIColor(ButtonFill(False, FHoverAmount * Ord(Enabled), FPressAmount));
    PenColor := MakeGDIColor(ButtonEdge(False, FHoverAmount * Ord(Enabled), FPressAmount));
  end;
  if Danger and Enabled then
  begin
    BgColor := MakeGDIColor(MixColor(clBlack, CloseButtonRed, 0.76 + 0.1 * MotionCurve(FHoverAmount) - 0.1 * MotionCurve(FPressAmount)));
    PenColor := 0;
  end;
  // Neutral keyboard cue: the owner wants no blue edges anywhere.
  if KeyboardFocus then
    if PlayerLightTheme then PenColor := MakeGDIColor($00A0968C)
    else PenColor := MakeGDIColor($00585858);
  if FFlat then
  begin
    PenColor := 0;
    BgColor := MakeGDIColor(DP_COLOR_TEXT, Round(26 * Max(MotionCurve(FHoverAmount), Ord(KeyboardFocus)) + 18 * MotionCurve(FPressAmount)));
  end;
  var RedClose := (Caption = #$00D7) and Enabled and (FHoverAmount + FPressAmount > 0);
  if RedClose then
  begin
    BgColor := MakeGDIColor(CloseButtonRed, Round(255 * (CloseButtonHover * MotionCurve(FHoverAmount) +
      (CloseButtonPress - CloseButtonHover) * MotionCurve(FPressAmount))));
    PenColor := 0;
  end;
  G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
    Rad := FCornerRadius * CurrentPPI / 96;
    D := Rad * 2;
    Path := TGPGraphicsPath.Create;
    try
      Path.AddArc(1, 1, D, D, 180, 90);
      Path.AddArc(1 + (Width - 2) - D, 1, D, D, 270, 90);
      Path.AddArc(1 + (Width - 2) - D, 1 + (Height - 2) - D, D, D, 0, 90);
      Path.AddArc(1, 1 + (Height - 2) - D, D, D, 90, 90);
      Path.CloseFigure;
      Brush := TGPSolidBrush.Create(BgColor);
      try G.FillPath(Brush, Path); finally Brush.Free; end;
      Pen := TGPPen.Create(PenColor, 1.0);
      try G.DrawPath(Pen, Path); finally Pen.Free; end;
    finally Path.Free; end;
    if FEllipsisIcon then
    begin
      var Dot: Single := 2.4 * CurrentPPI / 96;
      var Step: Single := 5 * CurrentPPI / 96;
      Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_TEXT));
      try
        for var Index := -1 to 1 do
          G.FillEllipse(Brush, (Width - Dot) / 2 + Index * Step,
            (Height - Dot) / 2, Dot, Dot);
      finally
        Brush.Free;
      end;
    end;
  finally G.Free; end;
  if FEllipsisIcon then Exit;
  Canvas.Font.Assign(Font);
  if PlayerIsEnglish and (Canvas.Font.Size > 8) and
     not SameText(Canvas.Font.Name, 'Segoe MDL2 Assets') then
    Canvas.Font.Size := Canvas.Font.Size - 1;
  Canvas.Font.Color := InkColor;
  if FHasGlyph then
  begin
    var Side := MulDiv(18, CurrentPPI, 96);
    var Gap := MulDiv(7, CurrentPPI, 96);
    var Words := Canvas.TextWidth(Caption);
    if FIconOnly then begin Words := 0; Gap := 0; end;
    Words := Min(Words, Width - Side - Gap - MulDiv(12, CurrentPPI, 96));
    var Left := (Width - Side - Gap - Words) div 2;
    var IconX := Left + Side div 2;
    R := Rect(Left + Side + Gap, 0, Left + Side + Gap + Words + 2, Height);
    if PlayerIsArabic then
    begin
      IconX := Width - IconX;
      R := Rect(Left - 2, 0, Left + Words, Height);
    end;
    G := TGPGraphics.Create(Canvas.Handle);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      G.SetPixelOffsetMode(PixelOffsetModeHalf);
      DrawUiGlyph(G, FGlyph, IconX, Height / 2, Side, MakeGDIColor(InkColor));
    finally G.Free; end;
    if FIconOnly then Exit;
  end
  else InflateRect(R, -MulDiv(5, CurrentPPI, 96), 0);
  SetBkMode(Canvas.Handle, TRANSPARENT);
  var Flags: UINT := DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
  if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
  DrawText(Canvas.Handle, PChar(Caption), Length(Caption), R, Flags);
end;

function TPlayerTextButton.InkColor: TColor;
begin
  if not Enabled then Result := DP_COLOR_MUTED
  else if Danger then Result := clWhite
  else if FIsAccent then Result := DP_COLOR_BG
  else Result := DP_COLOR_TEXT;
end;

procedure TPlayerTextButton.UseGlyph(Glyph: TUiGlyph);
begin
  FHasGlyph := True;
  FGlyph := Glyph;
  Invalidate;
end;

procedure TPlayerTextButton.SetIconOnly(Value: Boolean);
begin
  if FIconOnly = Value then Exit;
  FIconOnly := Value;
  if Value then begin Hint := Caption; ShowHint := True; end
  else ShowHint := False;
  Invalidate;
end;

function TPlayerTextButton.NeededWidth: Integer;
begin
  Canvas.Font.Assign(Font);
  if PlayerIsEnglish and (Canvas.Font.Size > 8) then Canvas.Font.Size := Canvas.Font.Size - 1;
  Result := Canvas.TextWidth(Caption) + MulDiv(28, CurrentPPI, 96);
  if FHasGlyph then Inc(Result, MulDiv(25, CurrentPPI, 96));
  if FIconOnly then Result := MulDiv(38, CurrentPPI, 96);
end;

procedure TPlayerTextButton.SetDefault(Value: Boolean);
begin
  FDefault := Value;
  IsAccent := Value;
  Invalidate;
end;

procedure TPlayerTextButton.Click;
begin
  if not Enabled then Exit;
  var Form := GetParentForm(Self);
  if (Form <> nil) and (ModalResult <> mrNone) then
    Form.ModalResult := ModalResult;
  inherited;
end;

procedure TPlayerTextButton.CMDialogKey(var Msg: TCMDialogKey);
begin
  if CanFocus and (KeyDataToShiftState(Msg.KeyData) = []) then
  begin
    var Form := GetParentForm(Self);
    if ((Msg.CharCode = VK_ESCAPE) and Cancel) or
       ((Msg.CharCode = VK_RETURN) and (Focused or
        (Default and ((Form = nil) or not (Form.ActiveControl is TPlayerTextButton))))) then
    begin
      Click;
      Msg.Result := 1;
      Exit;
    end;
  end;
  inherited;
end;

procedure TPlayerTextButton.CMDialogChar(var Msg: TCMDialogChar);
begin
  if CanFocus and IsAccel(Msg.CharCode, Caption) then
  begin
    Click;
    Msg.Result := 1;
  end
  else
    inherited;
end;

procedure TPlayerTextButton.CMFocusChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TPlayerTextButton.CMEnabledChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TPlayerTextButton.CMTextChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TPlayerTextButton.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then begin FIsPressed := True; if CanFocus then SetFocus; StartFade; end;
  inherited;
end;

procedure TPlayerTextButton.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if (Key = VK_SPACE) or (Key = VK_RETURN) then
  begin
    Key := 0;
    Click;
  end;
end;

constructor TPlayerProgress.Create(AOwner: TComponent);
begin
  inherited;
  FMax := 100;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
end;

procedure TPlayerProgress.SetMax(Value: Integer);
begin
  FMax := System.Math.Max(1, Value);
  SetPosition(FPosition);
  Invalidate;
end;

procedure TPlayerProgress.SetPosition(Value: Integer);
begin
  Value := EnsureRange(Value, 0, FMax);
  if FPosition = Value then Exit;
  FPosition := Value;
  Invalidate;
end;

procedure SmoothRound(Canvas: TCanvas; L, T, R, B, Diameter: Single);
begin
  if (R <= L) or (B <= T) then Exit;
  var G := TGPGraphics.Create(Canvas.Handle);
  var Brush := TGPSolidBrush.Create(MakeGDIColor(Canvas.Brush.Color));
  var Path := TGPGraphicsPath.Create;
  var D: Single := Min(Diameter, Min(R - L, B - T));
  if D <= 0 then Path.AddRectangle(MakeRect(L, T, R - L, B - T))
  else
  begin
    Path.AddArc(L, T, D, D, 180, 90);
    Path.AddArc(R - D, T, D, D, 270, 90);
    Path.AddArc(R - D, B - D, D, D, 0, 90);
    Path.AddArc(L, B - D, D, D, 90, 90);
    Path.CloseFigure;
  end;
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    G.FillPath(Brush, Path);
  finally Path.Free; Brush.Free; G.Free; end;
end;

procedure TPlayerProgress.Paint;
begin
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  Canvas.Pen.Style := psClear;
  Canvas.Brush.Color := DP_COLOR_BORDER;
  SmoothRound(Canvas, 0, 0, Width, Height, Height);
  var FillWidth := MulDiv(Width, Position, Max);
  if FillWidth = 0 then Exit;
  Canvas.Brush.Color := DP_COLOR_ACCENT;
  var Radius := Min(Height, FillWidth);
  if UseRightToLeftAlignment then
    SmoothRound(Canvas, Width - FillWidth, 0, Width, Height, Radius)
  else
    SmoothRound(Canvas, 0, 0, FillWidth, Height, Radius);
end;

function TPlayerCheckBox.GetChecked: Boolean;
begin
  Result := State = cbChecked;
end;

procedure TPlayerCheckBox.SetChecked(Value: Boolean);
begin
  if Value then State := cbChecked else State := cbUnchecked;
end;

procedure TPlayerCheckBox.SetState(Value: TCheckBoxState);
begin
  if FState = Value then Exit;
  FState := Value;
  if Showing and (CardParent(Parent) or (HelpKeyword = 'oncard')) then StartFade else FKnob := Ord(FState = cbChecked);
  Invalidate;
  if not (csLoading in ComponentState) then inherited Click;
end;

function TPlayerCheckBox.MoveParts(Elapsed: Double): Boolean;
begin
  MoveToward(FKnob, Ord(FState = cbChecked), 160, Elapsed);
  Result := FKnob <> Ord(FState = cbChecked);
end;

function SwitchWidth(Box: TPlayerCheckBox): Integer;
begin
  Box.HandleNeeded;
  Box.Canvas.Font.Assign(Box.Font);
  Box.Canvas.Font.Size := 9;
  Result := Box.Canvas.TextWidth(Box.Caption) + MulDiv(44, Box.CurrentPPI, 96);
end;

procedure DrawSwitch(G: TGPGraphics; X, Y, U, At, Near: Single; Enabled, RTL: Boolean);
begin
  var W: Single := 28 * U; var H: Single := 14 * U;
  // On dark a deep tone of the accent with a light knob: seen, never glaring.
  var Lit := ButtonFill(True, 0, 0);
  if not PlayerLightTheme then Lit := MixColor(DP_COLOR_ELEVATED, DP_COLOR_ACCENT, 0.46 + 0.08 * Near);
  var Track := MixColor(MixColor(DP_COLOR_ELEVATED, DP_COLOR_TEXT, 0.15 + 0.06 * Near), Lit, At);
  var Knob: TColor := clWhite;
  if not PlayerLightTheme then Knob := MixColor(MixColor(DP_COLOR_MUTED, DP_COLOR_TEXT, 0.4 * Near), RGB(244, 247, 250), At);
  if not Enabled then begin Track := MixColor(DP_COLOR_ELEVATED, Track, 0.5); Knob := MixColor(DP_COLOR_ELEVATED, DP_COLOR_MUTED, 0.6); end;
  var Path := TGPGraphicsPath.Create;
  var Brush := TGPSolidBrush.Create(MakeGDIColor(Track));
  try
    Path.AddArc(X, Y, H, H, 90, 180);
    Path.AddArc(X + W - H, Y, H, H, 270, 180);
    Path.CloseFigure;
    G.FillPath(Brush, Path);
    var Radius: Single := H / 2 - (2.6 - 0.5 * Near) * U;
    if RTL then At := 1 - At;
    var Middle: Single := X + H / 2 + (W - H) * At;
    Brush.SetColor(MakeGDIColor(Knob));
    G.FillEllipse(Brush, Middle - Radius, Y + H / 2 - Radius, 2 * Radius, 2 * Radius);
  finally Brush.Free; Path.Free; end;
end;

// On a card: the switch first and its words right beside it.
procedure TPlayerCheckBox.PaintSwitch;
begin
  var U: Single := CurrentPPI / 96;
  Canvas.Brush.Color := DP_COLOR_ELEVATED;
  Canvas.FillRect(ClientRect);
  if not Showing then FKnob := Ord(FState = cbChecked);
  var RTL := BiDiMode <> bdLeftToRight;
  var W: Single := 28 * U; var H: Single := 14 * U;
  var X: Single := 1;
  // Without words of its own it stands at the end of the card that has them.
  if RTL <> (Caption = '') then X := Width - W - 1;
  var Y: Single := (Height - H) / 2;
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    DrawSwitch(G, X, Y, U, MotionCurve(FKnob), MotionCurve(FHoverAmount), Enabled, RTL);
    if ShowsFocus(Self) then
    begin
      var Path := TGPGraphicsPath.Create;
      var Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_TEXT), U);
      try
        Path.AddArc(X - 1, Y - 1, H + 2, H + 2, 90, 180);
        Path.AddArc(X + W - H - 1, Y - 1, H + 2, H + 2, 270, 180);
        Path.CloseFigure;
        G.DrawPath(Pen, Path);
      finally Pen.Free; Path.Free; end;
    end;
  finally G.Free; end;
  if Caption = '' then Exit;
  Canvas.Font.Assign(Font);
  Canvas.Font.Size := 9;
  Canvas.Font.Color := DP_COLOR_TEXT;
  if not Enabled then Canvas.Font.Color := DP_COLOR_MUTED;
  SetBkMode(Canvas.Handle, TRANSPARENT);
  var R := Rect(Round(X + W + 11 * U), 0, Width, Height);
  var Flags: Cardinal := DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
  if RTL then begin R := Rect(0, 0, Round(X - 11 * U), Height); Flags := Flags or DT_RIGHT or DT_RTLREADING; end;
  DrawText(Canvas.Handle, PChar(Caption), Length(Caption), R, Flags);
end;

procedure TPlayerCheckBox.Click;
begin
  if Enabled then Checked := not Checked;
end;

procedure TPlayerCheckBox.BMClick(var Msg: TMessage);
begin
  Click;
  Msg.Result := 0;
end;

procedure PaintPlayerCheckBox(Control: TControl; Canvas: TCanvas; const Caption: string;
  State: TCheckBoxState; Focused: Boolean);
begin
  var R := Control.ClientRect;
  var Checked := State = cbChecked;
  var PPI := Control.CurrentPPI;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  if Control.Parent is TModernCardPanel then Canvas.Brush.Color := TModernCardPanel(Control.Parent).CardColor;
  if Control.Parent is TPanel then Canvas.Brush.Color := TPanel(Control.Parent).Color;
  Canvas.FillRect(R);
  var Side := MulDiv(16, PPI, 96);
  if Side > Control.Height - 2 then Side := Control.Height - 2;
  if Side <= 2 then Exit;
  var X := 1;
  var RTL := Control.BiDiMode <> bdLeftToRight;
  if RTL then X := Control.Width - Side - 1;
  var Y := (Control.Height - Side) div 2;
  var EdgeColor := DP_COLOR_SCROLL;
  var FillColor := DP_COLOR_ELEVATED;
  if Focused then EdgeColor := DP_COLOR_TEXT;
  if Checked and Control.Enabled then FillColor := DP_COLOR_ACCENT;

  var Graphics := TGPGraphics.Create(Canvas.Handle);
  var Shape := TGPGraphicsPath.Create;
  var Brush := TGPSolidBrush.Create(MakeGDIColor(FillColor));
  var Pen := TGPPen.Create(MakeGDIColor(EdgeColor));
  try
    Graphics.SetSmoothingMode(SmoothingModeAntiAlias); Graphics.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    var Diameter := Side * 0.48;
    var Edge := Side - 1;
    Shape.AddArc(X + 0.5, Y + 0.5, Diameter, Diameter, 180, 90);
    Shape.AddArc(X + 0.5 + Edge - Diameter, Y + 0.5, Diameter, Diameter, 270, 90);
    Shape.AddArc(X + 0.5 + Edge - Diameter, Y + 0.5 + Edge - Diameter, Diameter, Diameter, 0, 90);
    Shape.AddArc(X + 0.5, Y + 0.5 + Edge - Diameter, Diameter, Diameter, 90, 90);
    Shape.CloseFigure;
    Graphics.FillPath(Brush, Shape);
    Graphics.DrawPath(Pen, Shape);
    if State <> cbUnchecked then
    begin
      var MarkColor := DP_COLOR_BG;
      if not Control.Enabled or not Checked then MarkColor := DP_COLOR_MUTED;
      Pen.SetColor(MakeGDIColor(MarkColor));
      Pen.SetWidth(Side / 8);
      Pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
      if Checked then
      begin
        Graphics.DrawLine(Pen, X + Side * 0.24, Y + Side * 0.51, X + Side * 0.43, Y + Side * 0.70);
        Graphics.DrawLine(Pen, X + Side * 0.43, Y + Side * 0.70, X + Side * 0.76, Y + Side * 0.31);
      end
      else
        Graphics.DrawLine(Pen, X + Side * 0.27, Y + Side * 0.5, X + Side * 0.73, Y + Side * 0.5);
    end;
  finally
    Pen.Free;
    Brush.Free;
    Shape.Free;
    Graphics.Free;
  end;
  Canvas.Font.Assign(TPlayerCheckBox(Control).Font);
  Canvas.Font.Size := 8;
  Canvas.Font.Color := DP_COLOR_TEXT;
  if not Control.Enabled then Canvas.Font.Color := DP_COLOR_MUTED;
  SetBkMode(Canvas.Handle, TRANSPARENT);
  var Flags := DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
  if RTL then
  begin
    R.Right := X - MulDiv(8, PPI, 96);
    Flags := Flags or DT_RIGHT or DT_RTLREADING;
  end
  else R.Left := X + Side + MulDiv(8, PPI, 96);
  DrawText(Canvas.Handle, PChar(Caption), Length(Caption), R, Flags);
end;

procedure TPlayerCheckBox.Paint;
begin
  if CardParent(Parent) or (HelpKeyword = 'oncard') then PaintSwitch
  else PaintPlayerCheckBox(Self, Canvas, Caption, FState, ShowsFocus(Self));
end;

constructor TPlayerGraphicCheckBox.Create(AOwner: TComponent);
begin
  inherited;
  Cursor := crHandPoint;
  Width := 180;
  Height := 20;
end;

function TPlayerGraphicCheckBox.GetChecked: Boolean;
begin
  Result := FState = cbChecked;
end;

procedure TPlayerGraphicCheckBox.SetChecked(Value: Boolean);
begin
  if Value then State := cbChecked else State := cbUnchecked;
end;

procedure TPlayerGraphicCheckBox.SetState(Value: TCheckBoxState);
begin
  if FState = Value then Exit;
  FState := Value;
  Invalidate;
  if not (csLoading in ComponentState) then inherited Click;
end;

procedure TPlayerGraphicCheckBox.Click;
begin
  if Enabled then Checked := not Checked;
end;

procedure TPlayerGraphicCheckBox.CMTextChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TPlayerGraphicCheckBox.CMEnabledChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TPlayerGraphicCheckBox.Paint;
begin
  PaintPlayerCheckBox(Self, Canvas, Caption, FState, False);
end;

procedure TPlayerProgress.Resize;
begin
  inherited;
  Invalidate;
end;

procedure TPlayerSlider.Resize;
begin
  inherited;
  Invalidate;
end;

procedure TPlayerTextButton.Resize;
begin
  inherited;
  Invalidate;
end;

initialization
  RegisterClasses([TPlayerSlider, TPlayerTextButton, TPlayerCheckBox, TPlayerGraphicCheckBox, TModernCardPanel, TPlayerProgress]);

finalization
  FreeAndNil(GCachedAppIcon);

end.
