unit IPTVForm;

interface

uses PremiumParts, PlayerChrome, SettingsStore, UiTween, A19SlotMotion, System.Diagnostics,
  Winapi.Windows, Winapi.Messages, Winapi.ActiveX, Winapi.GDIPAPI, Winapi.GDIPOBJ, Winapi.ShellAPI, System.SysUtils, System.Classes, System.IniFiles,
  System.StrUtils, System.Generics.Collections, System.Generics.Defaults, System.Types, Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs,
  Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Grids, Vcl.Clipbrd, Vcl.Menus, CurvedControls, ComboMenus, PlaylistSource, ProgrammeGuide, IPTVCatalogSupport, IPTVSecrets, IPTVChannelPolicy, IPTVLiveSupport, IPTVLibraryServices, IPTVMetadata, IPTVSourceArchive, IPTVOfflineMedia, IPTVOfflineQueue, IPTVTaskScheduler, IPTVLibraryDB, IPTVSubscriptionMonitor;

type
  TStalkerPageState = (spsIdle, spsLoading, spsPartial, spsReady, spsFailed, spsCancelled);
  TStalkerPageBackoff = record
    Failures: Integer;
    RetryAt: UInt64;
  end;

  TIPTVLibraryGrid = class(TDrawGrid)
  private
    FWheelDelta: Integer;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure WndProc(var Message: TMessage); override;
  end;

  TIPTVScrollBar = class(TCustomControl)
  private
    FTopRow, FVisibleRows, FTotalRows: Integer;
    FGrabOffset: Integer;
    FDragging: Boolean;
    FLastDragTick: UInt64;
    FDragTimer: TTimer;
    FRailTrack: Boolean;
    FUseParentCardColor: Boolean;
    FOnScroll: TNotifyEvent;
    procedure FlushDrag(Sender: TObject);
    function ThumbRect: TRect;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CaptureChanged(var Msg: TMessage); message WM_CAPTURECHANGED;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  public
    constructor Create(AOwner: TComponent); override;
    procedure UpdateRows(TopRow, VisibleRows, TotalRows: Integer);
  end;

  TIPTVListBox = class(TListBox)
  private
    FScroll: TIPTVScrollBar;
    FUpdatingScroll: Boolean;
    FWheelDelta: Integer;
    FRowBuffer: TBitmap;
    FUseOwnBackground: Boolean;
    procedure UpdateScroll;
    procedure ScrollChanged(Sender: TObject);
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure WndProc(var Message: TMessage); override;
  public
    destructor Destroy; override;
    procedure InstallScroll(UseParentCardColor: Boolean = False);
    procedure ReserveScrollGutter(var Row: TRect);
  end;

  TChannelHealth = (chUnknown, chOnline, chOffline, chChecking);

  TIPTVChannel = class
  public
    Indexed: Boolean;
    VirtualIndex: Integer;
    GroupedVariantCount:Integer;
    LibraryEntry: TLibraryEntry;
    Name: string;
    Group: string;
    StreamUrl: string;
    MediaKind: string;
    ProviderID: string;
    ProviderCategoryID: string;
    SeriesKey,ContainerExtension:string;
    SeasonNumber,EpisodeNumber,ProviderTMDBID,ProviderYear:Integer;
    Synopsis, XtreamProgramme: string;
    XtreamInfoAfter: UInt64;
    XtreamProgrammeEnds: Int64;
    Capabilities: TIPTVMediaCapabilities;
    PlaybackOptions: TArray<string>;
    MetadataAfter: UInt64;
    Metadata: TMetadataSnapshot;
  private
    FQualityRank: Integer;
  public
    HistoryKey, FavoriteKey: string;
    ReadyKey: string; // the favorite key, already made by the worker that read the list
    LogoUrl: string;
    ArtworkPrimary: string;
    ArtworkCandidates: TArray<string>;
    TvgId: string;
    IsFavorite: Boolean;
    Health: TChannelHealth;
    Rating: Double;
    RatingSource: string;
    HealthLatencyMs: Integer;
    HealthCheckedAt: Cardinal;
    function QualityRank: Integer;
    function QualityLabel: string;
  end;

  // In indexed mode Count is the SQL result size. The enumerable contains only
  // resident rows; bulk commands must explicitly query the full SQL selection.
  // The getter never does disk/network work and returns a loading placeholder.
  TArtworkWorker = class(TThread)
  private
    FWork: TProc<TArtworkWorker>;
    FCancelRequest: TProc;
  protected
    procedure Execute; override;
  public
    Image: TGPImage;
    Delivered: Boolean;
    constructor Create(const Work: TProc<TArtworkWorker>);
    procedure TrackRequest(const Cancel: TProc);
    procedure CancelRequest;
    destructor Destroy; override;
  end;

  TIPTVChannelView = class
  private
    FItems:TList<TIPTVChannel>;
    FVirtual:Boolean;
    FTotal:Integer;
    FFetch:TFunc<Integer,TIPTVChannel>;
    function GetCount:Integer;
    function GetItem(Index:Integer):TIPTVChannel;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure Add(Value:TIPTVChannel);
    procedure AddRange(const Values:TEnumerable<TIPTVChannel>); overload;
    procedure AddRange(const Values:TArray<TIPTVChannel>); overload;
    procedure Insert(Index:Integer;Value:TIPTVChannel);
    procedure Sort(const Comparer:IComparer<TIPTVChannel>);
    function IndexOf(Value:TIPTVChannel):Integer;
    function ToArray:TArray<TIPTVChannel>;
    function GetEnumerator:TList<TIPTVChannel>.TEnumerator;
    procedure SetVirtual(Total:Integer;const Fetch:TFunc<Integer,TIPTVChannel>);
    procedure SetResidents(const Values:TArray<TIPTVChannel>);
    property Count:Integer read GetCount;
    property Items[Index:Integer]:TIPTVChannel read GetItem; default;
    property Virtual:Boolean read FVirtual;
  end;

  TIndexedChannelPage = class
  public
    Rows:TObjectList<TIPTVChannel>;
    LastUse:UInt64;
    constructor Create;
    destructor Destroy; override;
  end;

  // Permanent owner-drawn IPTV work area. Unlike A03-A05 it never captures
  // HWND pixels and never blends two layouts. Navigation, category rows and
  // visible catalog cards all have one paint owner in every frame.
  TFrmIPTV = class;
  // A23 retains exact-size, fully composed cards, not snapshots of a window.
  // A raster has one owner and a strict memory/count budget.
  TA23CardRaster = class
  public
    Bitmap: TBitmap;
    Bytes: Int64;
    LastUse: UInt64;
    destructor Destroy; override;
  end;
  TArtLook = record
    Solid, WideOn, TallOn: Boolean; // no holes; its sides, its top and bottom may go on
    Tone: TColor;
    Light: Integer;
  end;
  TRowFlowLayout = record
    W, H, ColGap, RowGap, Cols: Integer;
    Columns: Double;
  end;

  TIPTVStudioSurface = class(TCustomControl)
  private
    FHost: TFrmIPTV;
    FBuffer: TBitmap;
    FFrost: TGPBitmap; // the picture of the last title, out of focus
    // The grid while the side opens or closes: [0] with the side open, [1]
    // with it closed. Pictures of the cards by item*2+state.
    FMorph: TObjectDictionary<Integer,TBitmap>;
    FMorphStart, FMorphOffset: array[0..1] of Integer;
    FFrostKey: string;
    FPosterCache: TObjectDictionary<string,TGPBitmap>;
    FPosterLight: Boolean;
    FCardRasterEnabled: Boolean;
    FCardRasters: TObjectDictionary<string, TA23CardRaster>;
    FCardRasterSeen: TDictionary<string, UInt64>;
    FCardRasterFrame: UInt64;
    FCardRasterError: Boolean;
    FCardRasterBytes, FCardRasterPeak: Int64;
    FCardRasterUse, FCardRasterHits, FCardRasterMisses,
      FCardRasterBuilds, FCardRasterEvictions, FCardRasterFallbacks: UInt64;
    FCardRasterLogWritten: Boolean;
    FPath: TGPGraphicsPath;
    FClipPath: TGPGraphicsPath;
    FBrush: TGPSolidBrush;
    FPen: TGPPen;
    FClock: TTimer;
    FNav: TUiTween;
    FTabPill: TUiTween;
    FTabKey: string;
    FTabWide: array[0..1] of Integer;
    FHoverTab: Integer;
    FAccordion: TUiTween;
    FAccordionGoal: Integer;
    FReflow: TUiTween;
    FReflowFromColumns: Integer; // previous grid topology during FLIP
    FReflowOldRows, FReflowNewRows: Integer;
    FColumns, FFirstItem, FCategoryScroll: Integer;
    FColumnCommitDue: UInt64;
    // A19 is independently switchable. Approved A16 remains default.
    FA19Enabled: Boolean;
    FA19Motion: TA19SlotMotion;
    FA19Reverse: Boolean;
    FA21Start, FA21Target: Double;
    FA19DurationMs: Integer;
    FA19PendingScroll: Integer;
    // Pixel scroll inside the first visible row of the card grids; valid only
    // while FFirstItem still equals FRowOffsetItem.
    FRowOffset, FRowOffsetItem: Integer;
    FLayoutReady: Boolean;
    FHoverNav, FHoverCard, FHoverCategory: Integer;
    FRetryRect: TRect;
    FHoverTool: Integer;
    FPageTool, FBackTool: Integer; // the page of the rail that is open, the one a series came from
    FHoverToggle, FHoverView, FHoverProfile, FHoverHeart, FPressedToggle, FHoverContinue: Boolean;
    FHoverFilter, FHoverArrow, FPressedArrow: Integer;
    FFilterArrow: array[0..1] of TUiTween;
    FDragThumb, FThumbGrabY: Integer;
    FLastPaintMs: Double;
    FRowTextClip: TRect;
    FCategoryEdit: TEdit;
    FSeriesPane: TWinControl;
    FSortMenu, FQualityMenu: TMenuItem;
    FStopping: Boolean;
    FPill: TUiTween; // the chosen section on the rail, in rows * 100
    FPillGoal, FNavGoal: Integer;
    FToggleSpot: TPoint; FToggleTick: UInt64;
    FHomeHero, FHomeBanner, FHomeTabs, FHomeGrid, FHomeShelf: TRect;
    FHomeStale: Boolean;
    FNavSlides: Boolean; // the groups glide only when the viewer opens or closes them
    FBufferWhole: Boolean; // the last picture is still in the buffer
    FShelf: TArray<Integer>; // positions in FHost.FChannels
    FShelfSeen: Integer;
    FHomeCounts: array[1..3] of Int64;
    FShelfChannel: TIPTVChannel; // drawn now instead of a library card
    FHoverShelf, FHoverBanner: Integer;
    FHitPlay, FHoverPlay: Boolean;
    FLooks: TDictionary<string,TArtLook>;
    FActionsWidth, FHeadWidth: Integer;
    procedure ClearCardRasters;
    procedure FlushCardRasterStats;
    function ReserveCardRaster(Bytes: Int64): Boolean;
    function TryBlitCardRaster(G: TGPGraphics; Entry: TA23CardRaster;
      const R: TRect): Boolean;
    procedure DrawArtworkShimmer(G: TGPGraphics; const Art: TRect);
    // What is still being read stands in its final shape, under one calm wave.
    procedure Bone(G: TGPGraphics; const R: TRect; Radius: Integer; Owner: TWinControl = nil);
    procedure BoneCard(G: TGPGraphics; const R: TRect; Poster, Tile: Boolean; Owner: TWinControl = nil);
    procedure DrawBoneGrid(G: TGPGraphics; const View: TRect);
    function HomeComing: Boolean;
    function GridComing: Boolean;
    procedure DrawPageLoadStatus(G: TGPGraphics; const View: TRect);
    procedure DrawCardCore(G: TGPGraphics; Target: TCanvas; Index: Integer;
      const R: TRect; out LogoDrawn: Boolean);
    procedure TextAtCanvas(Target: TCanvas; const Value: string; const R: TRect;
      PtSize: Integer; Ink: TColor; Bold: Boolean = False; Center: Boolean = False);
    procedure CloseSeriesPane;
    procedure OpenComingSeries(const Title, PosterURL, Synopsis, Rating: string);
    function S(N: Integer): Integer;
    function Side(const Host: TRect; Near, Top, W, H: Integer): TRect;
    function HasGroups: Boolean;
    procedure SlideTab(Goal: Integer);
    procedure SettleNav;
    function RailRect: TRect;
    function HeaderTop: Integer;
    function OnDisc(const Card: TRect; const P: TPoint): Boolean;
    function DetailsShown: Boolean;
    procedure FlowHome;
    procedure CollectHome;
    function Finding: Boolean;
    function HomeCards: TRect;
    function BannerCard(Index: Integer): TRect;
    function ShelfCard(Index: Integer): TRect;
    function ShelfAt(const P: TPoint): Integer;
    procedure DrawNameArt(G: TGPGraphics; Target: TCanvas; const Name: string; const Art: TRect; Radius: Integer);
    procedure CMDragSpot(var Msg: TMessage); message CM_DRAGSPOT;
    function SideRect: TRect;
    function MainRect: TRect;
    function NavRect(I: Integer): TRect;
    function ToolRect(I: Integer): TRect;
    function ToolAt(const Spot: TPoint): Integer;
    function NavTravel: Double;
    function NavClock: UInt64;
    function CategoryHeight: Integer;
    function ListRowRect(Index: Integer): TRect;
    function CategoryRect: TRect;
    function GridRect: TRect;
    function HomeHeroRect: TRect;
    function HomeContinueRect: TRect;
    function HomeHeroArtRect: TRect;
    function HomeTabRect(Favorites: Boolean): TRect;
    function HomeTabCaption(Favorites: Boolean): string;
    function DetailsRect: TRect;
    function ViewToggleRect: TRect;
    function ProfileRect: TRect;
    function SectionArrowRect(Index: Integer): TRect;
    function FilterRect(Index: Integer): TRect;
    function CategoryRows: TRect;
    function CategoryLimit: Integer;
    function ScrollTrackRect(Category: Boolean): TRect;
    function ScrollThumbRect(Category: Boolean = False): TRect;
    procedure DrawScroll(G: TGPGraphics; Category: Boolean);
    procedure FilterMenuClosed(Sender: TObject);
    procedure DrawFilter(G: TGPGraphics; Index: Integer);
    function CardActionRect(const Card: TRect; Heart: Boolean): TRect;
    function CardScale(W: Integer): Double;
    function CS(Value, W: Integer): Integer;
    function CardPt(Value, W: Integer): Integer;
    function TilesShown: Boolean;
    function TilePicture(const Card: TRect; Poster: Boolean): TRect;
    procedure DrawTileWords(G: TGPGraphics; Target: TCanvas; Channel: TIPTVChannel; const Card, Art: TRect);
    function LookOf(const Name: string; Picture: TGPBitmap): TArtLook;
    function DrawPicture(G: TGPGraphics; const Url: string; Logo: TGPImage; const Art: TRect; Radius: Integer; Poster: Boolean): Boolean;
    function MaxFirstItem: Integer;
    function CardRect(Index, Cols: Integer): TRect;
    function RowFlowEnabled: Boolean;
    function LiveColumns: Integer;
    function RowFlowHeightFor(W: Integer): Integer;
    function RowFlowWidthFor(H: Integer): Integer;
    function RowFlowLayoutFor(Avail: Integer): TRowFlowLayout;
    function RowFlowLayout: TRowFlowLayout;
    function RowFlowRowPitch: Integer;
    function RowOffset: Integer;
    function RowFlowScrollPos: Integer;
    function RowFlowScrollMax: Integer;
    procedure SetRowFlowScrollPos(Value: Integer);
    function RowFlowCardWidth: Integer;
    function RowFlowCardHeight: Integer;
    function RowFlowColumns(const View: TRect): Double;
    procedure RowFlowMetrics(const View: TRect; out W,H,Gap: Integer;
      out Strip: Double);
    function RowFlowFragment(const View: TRect; W,H,Gap,Row,Item: Integer;
      Strip: Double; out Card, Fragment: TRect): Boolean;
    procedure DrawRowFlow(G: TGPGraphics; const View: TRect);
    function MorphLayout(State: Integer): TRowFlowLayout;
    procedure PrepareMorph(State: Integer);
    function DrawMorph(G: TGPGraphics; const View: TRect): Boolean;
    function AnimatedCardRect(Index: Integer): TRect;
    function A19Identity(Index: Integer): string;
    function A19UpdateVisualRects: Boolean;
    function A21RouteProgress: Double;
    procedure A21Retarget(const Target: Double; Tick: UInt64; Duration: Integer);
    procedure CommitColumnsA19;
    function A20DesiredColumns: Integer;
    function VisibleColumns: Integer;
    function ReflowProgress: Double;
    function CardAt(X, Y: Integer; out Index: Integer; out Heart: Boolean): Boolean;
    procedure EnsureBuffer;
    procedure EvictPosterRaster(const KeepUrl: string);
    procedure DrawEdgeBackdrop(G: TGPGraphics; const Url: string; Picture: TGPBitmap;
      const Inner: TGPRect; const Art: TRect; Beside: Boolean);
    procedure ShapePath(const R: TRect; Rad: Integer; Inset: Single);
    procedure RoundRect(G: TGPGraphics; const R: TRect; Rad: Integer;
      FillColor: TColor; EdgeColor: TColor = clNone; FillAlpha: Byte = 255);
    procedure TextAt(const Value: string; const R: TRect; PtSize: Integer;
      Ink: TColor; Bold: Boolean = False; Center: Boolean = False);
    procedure DrawSidebar(G: TGPGraphics; RailOnly: Boolean = False);
    procedure RenderRail;
    function ShelfComing: Boolean;
    function HomeAmount: Integer;
    procedure DrawCatalog(G: TGPGraphics);
    procedure DrawCard(G: TGPGraphics; Index: Integer; const R: TRect);
    procedure DrawHome(G: TGPGraphics);
    procedure DrawGlass(G: TGPGraphics; const R: TRect; Radius: Integer; Lit: Boolean);
    procedure DrawContinue(G: TGPGraphics; const Hero: TRect);
    procedure DrawDetails(G: TGPGraphics);
    procedure Render;
    procedure ClockTick(Sender: TObject);
    procedure CategoryChanged(Sender: TObject);
    procedure CategoryInputExit(Sender: TObject);
    procedure FilterMenuClick(Sender: TObject);
    procedure OpenFilterMenu(Kind: Integer; const Bounds: TRect);
    procedure PositionInputs;
    procedure PlaceTools;
    procedure PlaceGroupEdit;
    procedure CommitColumns;
    procedure SyncAccordion;
    procedure WmEraseBkgnd(var M: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure CmMouseLeave(var M: TMessage); message CM_MOUSELEAVE;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
    procedure DblClick; override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Stop;
    procedure ToggleSidebar;
    function A26Viewport: TRect;
    function A26SectionRect(Index: Integer): TRect;
    function A26FlowColumns: Double;
    function A26CheckHitMap: Integer;
    function ToggleRect: TRect;
    function OnToggle(X, Y: Integer): Boolean;
    function WordWidth(const Value: string): Integer;
    function RoomyTools: Boolean;
    function FilterName(Index: Integer): string;
    function FilterValue(Index: Integer): string;
    procedure SectionChanged;
    procedure CatalogChanged(ResetScroll: Boolean = False);
    procedure RefreshInputBounds;
    function InspectArtworkCard(Index: Integer; out Card, View: TRect;
      out FirstItem: Integer): Boolean;
    property PaintMilliseconds: Double read FLastPaintMs;
    // Test-only observers: read-only, no timers, work, or render changes.
    function A20CurrentColumns: Integer;
    function A20ExpectedColumns: Integer;
    function A20NavigationWidth: Integer;
    function A20NavigationCollapsed: Boolean;
    function A20MotionIdle: Boolean;
  end;

  TFrmIPTV = class(TPlayerWindow)
    pnlTop: TPanel;
    lblSearch: TLabel;
    lblChannelCount: TLabel;
    edtSearch: TEdit;
    btnSwitchServer: TPlayerTextButton;
    btnAddM3U: TPlayerTextButton;
    btnConnectXtream: TPlayerTextButton;
    btnOpenLocalM3U: TPlayerTextButton;
    btnRefresh: TPlayerTextButton;
    btnExportM3U: TPlayerTextButton;
    pnlCategories: TPanel;
    lblCatTitle: TLabel;
    lstCategories: TIPTVListBox;
    pnlMain: TPanel;
    lstChannels: TIPTVListBox;
    pnlChannelInfo: TPanel;
    lblInfoName: TLabel;
    lblInfoEPG: TLabel;
    lblInfoUrl: TLabel;
    lblInfoBadge: TLabel;
    pnlBottom: TPanel;
    btnWatch: TPlayerTextButton;
    btnFav: TPlayerTextButton;
    btnCopyUrl: TPlayerTextButton;
    btnEPG: TPlayerTextButton;
    btnCheckHealth: TPlayerTextButton;
    btnRecordStream: TPlayerTextButton;
    btnClose: TPlayerTextButton;
    OpenDialogM3U: TOpenDialog;
    SaveDialogExport: TSaveDialog;

    // IPTV Connection Hub / Welcome Portal
    pnlWelcomeHub: TPanel;
    pnlHubCard: TPanel;
    lblHubTitle: TLabel;
    lblHubSubtitle: TLabel;
    grpConnType: TGroupBox;
    rbXtream: TRadioButton;
    rbStalkerMac: TRadioButton;
    rbM3UUrl: TRadioButton;
    rbLocalFile: TRadioButton;
    rbDemo: TRadioButton;
    grpCredentials: TGroupBox;
    lblServerUrl: TLabel;
    edtServerUrl: TEdit;
    btnBrowseFile: TPlayerTextButton;
    lblUsernameOrMac: TLabel;
    edtUsernameOrMac: TEdit;
    lblPassword: TLabel;
    edtPassword: TEdit;
    chkRememberPortal: TPlayerCheckBox;
    lblPortalHint: TLabel;
    btnConnectPortal: TPlayerTextButton;
    btnCancelHub: TPlayerTextButton;

    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure LayoutStudio(Sender: TObject);
    procedure edtSearchChange(Sender: TObject);
    procedure lstCategoriesClick(Sender: TObject);
    procedure lstChannelsClick(Sender: TObject);
    procedure lstChannelsDblClick(Sender: TObject);
    procedure btnWatchClick(Sender: TObject);
    procedure btnFavClick(Sender: TObject);
    procedure btnCopyUrlClick(Sender: TObject);
    procedure btnEPGClick(Sender: TObject);
    procedure btnCheckHealthClick(Sender: TObject);
    procedure btnRecordStreamClick(Sender: TObject);
    procedure CheckStreamHealth(Channel: TIPTVChannel);
    procedure CheckAllStreamsHealth;
    procedure btnExportM3UClick(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);
    procedure btnAddM3UClick(Sender: TObject);
    procedure btnConnectXtreamClick(Sender: TObject);
    procedure btnOpenLocalM3UClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure lstCategoriesDrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
    procedure lstChannelsDrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
    procedure lstChannelsKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure edtSearchKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure rbConnTypeClick(Sender: TObject);
    procedure btnBrowseFileClick(Sender: TObject);
    procedure btnConnectPortalClick(Sender: TObject);
    procedure btnCancelHubClick(Sender: TObject);
    procedure btnSwitchServerClick(Sender: TObject);
    procedure WMDropFiles(var Msg: TWMDropFiles); message WM_DROPFILES;
  private
    FChannels: TObjectList<TIPTVChannel>;
    FFilteredChannels: TIPTVChannelView;
    FStepLinks: TArray<string>;
    FStepIndex: Integer;
    FStepTimer: TTimer;
    FStepping: Boolean;
    FIndexedPages:TObjectDictionary<Integer,TIndexedChannelPage>;
    FIndexedCursors:TDictionary<Integer,TLibraryCursor>;
    FIndexedPending:TDictionary<Integer,Boolean>;
    FIndexedRetry:TDictionary<Integer,UInt64>;
    FIndexedFailures:TDictionary<Integer,Integer>;
    FIndexedCategories:TArray<TLibraryCategory>;
    FIndexedCounts:TDictionary<string,TLibraryCatalogCount>;
    FIndexedScope,FIndexedQueryKey,FIndexedAutoSyncScope:string;
    FIndexedQuery:TLibraryCatalogQuery;
    FGroupLiveChannels:Boolean;
    FIndexedCount:TLibraryCatalogCount;
    FIndexedAvailable,FIndexedCounting,FIndexedSelectionPending:Boolean;
    FIndexedEpoch,FFavoritesEpoch:Cardinal;
    FIndexedPlaceholder:TIPTVChannel;
    FIndexedRefreshTimer,FIndexedRetryTimer:TTimer;
    FIndexedCountAttempts:Integer;
    FIndexedCountRetryAt:UInt64;
    FIndexedRefreshAuto,FIndexedKeepPosition:Boolean;
    // Same Home query re-applied (history/state refresh): page 0 stays on
    // screen and is replaced in place when its fresh copy arrives.
    FIndexedAppliedKey:string; FIndexedReplaceFirstPage:Boolean;
    FHomeSwapFrozen:Boolean; FHomeSwapTimer:TTimer;
    procedure FreezeHomeSwap;
    procedure ThawHomeSwap(Sender:TObject); procedure TryThawHomeSwap;
    procedure ScheduleIndexedRefresh(AutomaticSync:Boolean=True);
    procedure IndexedRefreshTick(Sender:TObject);
    procedure RefreshIndexedCatalog(AutomaticSync:Boolean);
    procedure ResetIndexedView;
    procedure SoftResetIndexedView;
    function StartIndexedView:Boolean;
    function KeptFeature:TIPTVChannel;
    function IndexedChannelAt(Index:Integer):TIPTVChannel;
    procedure RequestIndexedPage(Page:Integer);
    procedure RequestIndexedCount;
    procedure IndexedRetryTick(Sender:TObject);
    procedure QueueIndexedRetry;
    procedure IndexedPageFailed(Page:Integer;const ErrorText:string;Delay:Cardinal);
    procedure PublishIndexedCount;
    procedure RebuildIndexedCategories;
    function IndexedCountCaption(const Kind,Group,Caption:string):string;
    procedure HydrateIndexedSelection(Channel:TIPTVChannel);
    procedure LoadIndexedFavorites(const Keys:TArray<string>);
    procedure ExportIndexedM3U;
    procedure RefreshAfterStateWrite;
    procedure FindIndexedRelated(const Entry:TLibraryEntry;NextEpisode:Boolean);
    procedure ToggleCatalogChannelGrouping;
    procedure RememberIndexedEntry(const Entry:TLibraryEntry);
    procedure RememberPlayed(const Entry:TLibraryEntry;const Link:string;const Options:TArray<string>);
    procedure KeepHomeEntry(const Entry:TLibraryEntry);
    function SeedHome:Boolean;
    procedure SetCardsInRow(Value: Integer);
    procedure CardsInRowClick(Sender: TObject);
    function WithUnsaved(const Rows:TArray<TLibraryEntry>):TArray<TLibraryEntry>;
    function EntryOfChannel(Ch:TIPTVChannel):TLibraryEntry;
  private
    FCategories: TStringList;
    FLastM3USource: string;
    FGuide: TProgrammeGuide;
    FProviderGuide: TProgrammeGuide;
    FChannelPolicy: TChannelPolicy;
    FPolicyScope, FIndexScope: string;
    FPolicyDirty, FMetadataPending, FRadioPending: Boolean;
    FFilterViewKey: string;
    FOnDemandGeneration: Integer;
    FForceCatalogReload, FCacheOnlyConnect: Boolean;
    FRadioNextPage: Integer;
    FHealthBusy: Boolean;
    FOfflineWorkerRunning, FRadioOnly: Boolean;
    FOfflineRetryTimer: TTimer;
    FOfflineThread: TThread;
    FLibraryQuerySerial, FGuideParseSerial, FMetadataSerial: Cardinal;
    FLibrarySyncToken: IIPTVCancelToken;
    FCoreProfile: string;
    FCoreStatus: string;
    FIndexedGuideKey:string;
    FIndexedGuideAfter:UInt64;
    FCompatibilityPartial:Boolean;
    FPendingLibraryEntry: TLibraryEntry;
    FPendingLibraryTimer: TTimer;
    FPendingLibraryDeadline: UInt64;
    FPendingLibraryAttempted, FIndexedResolvePending: Boolean;
    FLibraryOpenSerial:Cardinal;
    FPageSerial:Integer;
    FLatestScope:string; // whose newest titles were asked for, and when
    FLatestAt:UInt64;
    FLatestPage:Integer;
    FPictureAsked:TDictionary<string,UInt64>; // titles without a picture, and when it was asked for
    FPictureBusy:Boolean;
    FPictureNext:UInt64;
    FSuggested:TArray<TLibraryEntry>; // for a page that is still empty
    FSuggestedScope:string;
    FRequestedGuideID: string;
    FRequestedGuideArchive: Boolean;
    FArchiveTask: IIPTVCancelToken;
    FArchiveSerial: Cardinal;
    FOfflineQueue:IOfflineQueue;
    FProviderGuidePending: string;
    FProviderGuidePendingSince: UInt64;
    FGuideAnswerTimer: TTimer;
    FProviderGuideRequests: TDictionary<string,UInt64>;
    FProviderGuideEmpty: TDictionary<string,UInt64>;
    FStalkerSearchTimer: TTimer;
    FStalkerSearchText: string;
    FGuideURL: string;
    FLoadingGuide: Boolean;
    FStalkerPortal, FStalkerMAC: string;
    FRequest: IPlaylistRequest;
    FRequestTimer: TTimer;
    FPendingProfileTimer: TTimer;
    FPendingProfileID: string;
    FPendingProfileAction: TModalResult;
    FGuideTimer: TTimer;
    FRequestURL: string;
    FXtreamTyped, FXtreamRefresh: Boolean;
    FXtreamLoaded, FXtreamPending: set of 2..3;
    FProfileName: string;
    FCatalogCacheFile, FCachedCatalog, FLastLoadedCacheFile: string;
    FCachePreparing, FCatalogPreview, FKeepPreviewChannels: Boolean;
    FPreviewGeneration: Cardinal;
    FResolvingMovie: string;
    FResolvingMovieGeneration: Cardinal;
    FMoviePlayIntent: Cardinal;
    FCancelStalkerCatalog: TProc;
    FPortalMovieTotal, FPortalSeriesTotal: Integer;
    FMovieLoadFinished, FSeriesLoadFinished, FCatalogLoadFailed: Boolean;
    FMovieLoadFailed, FSeriesLoadFailed: Boolean;
    FStalkerTitleIDs: TDictionary<string, TIPTVChannel>;
    FStalkerCatIDs: TDictionary<string, string>;
    FCountRefreshTimer: TTimer;
    FLoadedStalkerCats: TDictionary<string, Boolean>;
    FStalkerNextPage, FStalkerPageRows, FStalkerPageTotals, FStalkerEmptyPages: TDictionary<string, Integer>;
    FStalkerPageStates: TDictionary<string, TStalkerPageState>;
    FStalkerPageBackoff: TDictionary<string, TStalkerPageBackoff>;
    FStalkerRetryTimer: TTimer;
    FStalkerRetryKey: string;
    FStalkerRetryGeneration: Cardinal;
    FStalkerDetailIntent: Cardinal;
    FStalkerPageIDs: TObjectDictionary<string, TDictionary<string, Boolean>>;
    // Provider-order membership is per query; FChannels remains the object owner.
    FStalkerPageOrder: TObjectDictionary<string,TList<string>>;
    FStalkerPendingKey, FStalkerSourceStamp: string;
    FStalkerPendingNext: Boolean;
    FStalkerViewTrace: TStringList;
    FStalkerViewTracePath: string;
    FLastDownloadTimings: string;
    FLastCatalogInteraction: UInt64;
    FLogoCache: TObjectDictionary<string, TGPImage>;
    FLogoPending: TDictionary<string, Boolean>;
    FArtworkFailures: TDictionary<string, TStalkerPageBackoff>;
    FArtworkTrace: TDictionary<string, string>;
    FArtworkResume: TTimer;
    FArtworkRendered: TDictionary<TIPTVChannel, UInt64>;
    FArtworkTimer: TTimer;
    FArtworkPulseTimer: TTimer;
    FPulseAfter: UInt64;
    FBoneOwner: TWinControl; // what has skeletons on it now
    FArtworkVisible: TDictionary<string, Boolean>;
    FArtworkUse: TDictionary<string, UInt64>;
    FArtworkEpoch: Cardinal;
    FArtworkSuspended: Boolean;
    FArtworkWorkers: Integer;
    FArtworkThreads:TObjectList<TArtworkWorker>;
    FArtworkBytes: Int64;
    FMeasureLog: TStringList;
    FMeasurePath, FMeasureSalt: string;
    FMeasureSeen: TDictionary<string,Boolean>;
    FMeasureOverflow: Boolean;
    FArtworkCleanupAt: UInt64;
    FLogoWindowAlive: TFunc<Boolean>;
    FCloseLogoWindow: TProc;
    FCategoryCard, FChannelCard: TModernCardPanel;
    FChannelHeading: TLabel;
    FLibraryGrid: TDrawGrid;
    FLibraryStarHover: TRect;
    FLibraryRail: TModernCardPanel;
    FNavigationToggle: TModernVectorButton;
    FStudioSurface: TIPTVStudioSurface;
    FInStudioLayout: Boolean;
    FNavigationWidth: Integer;
    FAccordionViewport: TPanel;
    FBrandIcon: TModernVectorButton;
    FTitleHintCard: TModernCardPanel;
    FTitleHintLabel: TLabel;
    FBrandTitle, FBrandSubtitle, FLibraryCount, FLibraryCountTitle: TLabel;
    FLibrarySummary, FLibraryCountBadge, FProfileRule, FChannelFlyout: TModernCardPanel;
    FSectionArrows: array[1..3] of TModernVectorButton;
    FChannelFlyoutClose: TModernVectorButton;
    FNavigationBody: TPanel;
    FCategoryHeight, FCategoryTargetHeight: Integer;
    FCategoryListHeight: Integer;
    FNavigationOffset, FNavigationOverflow: Integer;
    FChannelFlyoutTitle: TLabel;
    FChannelFlyoutList: TIPTVListBox;
    FFlyoutChannels: TIPTVChannelView;
    FFlyoutPages:TObjectDictionary<Integer,TIndexedChannelPage>;
    FFlyoutCursors:TDictionary<Integer,TLibraryCursor>;
    FFlyoutPending:TDictionary<Integer,Boolean>;
    FFlyoutRetry:TDictionary<Integer,UInt64>;
    FFlyoutAttempts:TDictionary<Integer,Integer>;
    FFlyoutQuery:TLibraryCatalogQuery;
    FFlyoutCount:TLibraryCatalogCount;
    FFlyoutEpoch:Cardinal;
    FFlyoutCountRetryAt:UInt64;
    FFlyoutCountAttempts:Integer;
    FFlyoutCounting,FFlyoutSearchPending,FFlyoutFailed:Boolean;
    FFlyoutPlaceholder:TIPTVChannel;
    FFlyoutTimer:TTimer;
    FFlyoutCategoryMode:Boolean;
    FFlyoutCatIDs:TArray<TObject>;
    FFlyoutCatText:TArray<string>;
    FFlyoutCatCurrent:Integer;
    FFlyoutCatSig:string;
    FProfileImage: TGPImage;
    FCatalogFavorites, FCatalogLive, FCatalogMovies, FCatalogSeries: Integer;
    FSectionGroups: TDictionary<string,Integer>;
    FCategoryHotIndex, FFlyoutHotIndex, FChannelHotIndex: Integer;
    FProfilePicture: TPaintBox;
    FTopSearchCard, FCategorySearchCard, FOverlaySearchCard, FResultCountCard: TModernCardPanel;
    FCategorySearch, FOverlaySearch, FFlyoutSearch: TEdit;
    FFlyoutSearchCard: TModernCardPanel;
    FVisibleCategories: TIPTVListBox;
    FVisibleCategoriesKey: string;
    FQuality, FSort: TPlayerDropList;
    FRatingMode: Boolean;
    FResultBadge: TModernCardPanel;
    FResultNumber, FResultUnit: TLabel;
    FSearchOverlay: TModernCardPanel;
    FSearchClose: TPlayerTextButton;
    FNavigationCollapsed, FCategoriesCollapsed: Boolean;
    FLibraryScroll: TIPTVScrollBar;
    FLibrarySections: array[0..4] of TModernVectorButton;
    FSwitchProfile: TModernVectorButton;
    FHubProfiles: TPlayerTextButton;
    FGridToggle: TModernVectorButton;
    FRecentChannels: TStringList;
    FHomeHistory: Boolean;
    FHomeFavoritesOnly: Boolean;
    FHomeHero: TModernCardPanel;
    FHomeHistoryDirty: Boolean;
    FHeroTitle, FHeroMeta: TLabel;
    FHomeEmpty: TLabel;
    FHeroPlay, FRecentTab, FFavoriteTab: TPlayerTextButton;
    FFeaturedChannel: TIPTVChannel;
    FKeptFeature: TIPTVChannel;
    FKeptScope: string;
    FHomeKept: TArray<TLibraryEntry>; // what Home showed last, newest first
    FHomeKeptScope: string;
    FCardsInRow: Integer; // 0: as many as fit
    FHomeUnsaved: TArray<TLibraryEntry>; // played, not written yet
    FHomeWhole: Boolean; // the first page is all of it
    FSavedRows: TDictionary<string,Integer>; // what the library already has
    FSavedScope: string;
    FSaveRows: TList<TLibraryEntry>; // gathered a little at a time, written as one
    FSaveItems: TList<TIPTVCatalogItem>;
    FSavePos: Integer;
    FSaveAgain: Boolean;
    FSaveTimer: TTimer;
    FHeroArt: TPaintBox;
    FSection: Integer;
    FLastAppliedSection: Integer;
    FLastAppliedCatIndex: Integer;
    FClosingForm: Boolean;
    FConnectingSince: UInt64;
    FConnectionNote: string; // how the connection is going, under the name of the source
    FHubHiddenForCache: Boolean;
    FOpening: Boolean; // connected, but Home is not whole yet: the connect window still stands
    FOpeningTimer: TTimer;
    FKeptFor: string; // the source the next three belong to
    FHomeShape: Integer; // how Home looked last: recent titles * 2, + 1 when the newest is a channel
    FHomeAnswered: string; // the source whose history is known
    FHomeAskedAt: UInt64;
    FLiveKept: Integer; // the live channels counted the last time this source was open
    FArtworkMiss: TDictionary<string,Boolean>; // not on this computer: needs the network
    procedure TellConnection(const Words: string);
    procedure ChangeLibrarySection(Sender: TObject);
    procedure ChangeHomeShelf(Sender: TObject);
    procedure PlayFeatured(Sender: TObject);
    procedure PaintFeaturedArt(Sender: TObject);
    procedure PlayChannel(Ch: TIPTVChannel);
    procedure UpdateFeaturedDetails;
    function HomeProgramme(Channel: TIPTVChannel): string;
    procedure RememberChannel(Channel: TIPTVChannel);
    function RecentRank(Channel: TIPTVChannel): Integer;
    function LibraryStarRect(const Card: TRect): TRect;
    procedure SetLibraryStarHover(const Bounds: TRect);
    procedure LibraryMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure LibraryMouseLeave(Sender: TObject);
    procedure ToggleNavigation(Sender: TObject);
    procedure PositionStudioSurface;
    procedure ChangeLibrarySectionCore(Sender: TObject);
    procedure ToggleChannelFlyout(Sender: TObject);
    procedure CloseChannelFlyout(Sender: TObject);
    procedure FilterFlyout(Sender: TObject);
    procedure InitializeFlyoutCatalog;
    procedure ResetFlyoutCatalog;
    procedure DestroyFlyoutCatalog;
    function FlyoutCaption:string;
    function CanUseIndexedFlyout:Boolean;
    function IndexedFlyoutCurrent(Epoch:Cardinal):Boolean;
    procedure StartIndexedFlyout;
    procedure PublishIndexedFlyoutCount;
    procedure QueueFlyoutRetry;
    function FlyoutPageVisible(Page:Integer):Boolean;
    procedure PruneFlyoutRetries;
    procedure FailFlyoutCatalog(const ErrorText:string);
    procedure FlyoutCatalogTick(Sender:TObject);
    procedure RequestIndexedFlyoutCount;
    procedure RequestVisibleFlyoutPages;
    function IndexedFlyoutChannelAt(Index:Integer):TIPTVChannel;
    procedure RequestIndexedFlyoutPage(Page:Integer);
    procedure ArrowMouseEnter(Sender: TObject);
    procedure ArrowMouseLeave(Sender: TObject);
    procedure DrawFlyoutChannel(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
    procedure PlayFlyoutChannel(Sender: TObject);
    procedure FlyoutKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FlyoutMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure FlyoutMouseLeave(Sender: TObject);
    procedure FlyoutMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure SyncFlyoutCategories(Force: Boolean);
    procedure DrawFlyoutCategory(Index: Integer; Rect: TRect; State: TOwnerDrawState);
    procedure ChooseFlyoutCategory(Index: Integer);
    procedure PaintSidebarProfile(Sender: TObject);
    procedure UpdateSidebarProfile;
    procedure SyncRailBounds;
    procedure FindCategory(Sender: TObject);
    procedure CategoryMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure CategoryMouseLeave(Sender: TObject);
    procedure ChannelMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ChannelMouseLeave(Sender: TObject);
    procedure ChooseVisibleCategory(Sender: TObject);
    procedure ChangeLibraryFilters(Sender: TObject);
    procedure UpdateLibraryFilterMode;
    procedure ToggleSearchOverlay(Sender: TObject);
    procedure OverlaySearchChange(Sender: TObject);
    procedure LibraryMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ToggleLibraryView(Sender: TObject);
    procedure LayoutLibrary;
    procedure LayoutResultCount;
    procedure UpdateLibraryScroll(Sender: TObject);
    procedure ScrollLibrary(Sender: TObject);
    procedure DrawLibraryCell(Sender: TObject; ACol, ARow: Longint;
      Cell: TRect; State: TGridDrawState);
    procedure SelectLibraryCell(Sender: TObject; ACol, ARow: Longint; var CanSelect: Boolean);
    procedure EnsureChannelLogoAsync(const AUrl: string);
    procedure SelectArtworkAlternative(Channel: TIPTVChannel);
    procedure ResumeArtwork(Sender: TObject);
    procedure PrimeArtwork(const Wanted: TArray<string>);
    procedure PrimeSurface;
    procedure ScheduleArtwork;
    function ArtworkMayRequest(const URL: string): Boolean;
    function ArtworkIsLoading(const URL: string): Boolean;
    procedure ArtworkPulseTick(Sender: TObject);
    procedure ResetArtworkSource;
    procedure CacheDecodedArtwork(const URL: string; var Image: TGPImage);
    procedure MeasureArtwork(Channel: TIPTVChannel; const EventName: string);
    procedure MeasureEvent(const EventName, Key: string; A,B,C: Integer;
      const Detail: string = '');
    procedure MeasureView(const Key: string; Total, NextPage: Integer);
    procedure MaybeFillStalkerViewport;
    procedure RestoreStalkerCounts(const Portal, MAC: string);
    procedure ReloadStalkerPage;
    procedure CountRefreshTick(Sender: TObject);
    function StalkerCountCaption(const Kind, Group, Caption: string; Loaded: Integer): string;
    procedure RefreshStalkerCountLabels;
    procedure ArtworkTick(Sender: TObject);
    procedure LoadCatalogCache(const SourceKey: string);
    procedure PrepareDownloadedCatalog(const Content: string);
    procedure StartStalkerOnDemand;
    procedure RequestSelectedStalkerPage(NextPage: Boolean);
    procedure PublishXtreamSection(const Items: TArray<TIPTVCatalogItem>; Section, Offset: Integer;
      Generation: Cardinal; const Alive: TFunc<Boolean>);
    procedure ResetStalkerSource;
    procedure InstallCatalogSnapshot(var Incoming: TObjectList<TIPTVChannel>);
    procedure SetStalkerPageMembership(const Key: string;
      Titles: TObjectList<TIPTVChannel>; Replace: Boolean);
    procedure ServicePendingStalkerPage;
    procedure TraceStalkerView(const Key: string);
    procedure RetrySelectedStalkerPage(Sender: TObject);
    function ActiveStalkerPageKey: string;
    procedure MergeStalkerTitles(Titles: TObjectList<TIPTVChannel>);
    procedure UpdateStalkerCategoryCounts(FirstIndex: Integer);
    procedure PlayStalkerTitle(Ch: TIPTVChannel);
    procedure BeginStalker(const Portal, MAC: string);
    procedure BeginOpening;
    procedure RevealLibrary;
    procedure FinishOpening(Sender: TObject);
    procedure ReadKept;
    procedure KeepHomeShape(Amount: Integer; Live: Boolean);
    procedure KeepLiveTotal;
    procedure DownloadTick(Sender: TObject);
    procedure GuideTick(Sender: TObject);
    procedure RefreshProgrammeGuide(Sender: TObject);
    procedure RequestProviderGuide(Channel: TIPTVChannel; FullSchedule: Boolean = False);
    procedure RequestIndexedGuide(Channel:TIPTVChannel);
    procedure ResetSourceData;
    procedure RetireCatalog;
    procedure CommitStalkerSearch(Sender: TObject);
    function CurrentSourceKey: string;
    function RefreshChannelPolicy: Boolean;
    function ChannelCategoryKey(Channel: TIPTVChannel): string;
    function ChannelPermitted(Channel: TIPTVChannel): Boolean;
    procedure ApplyPolicyChange;
    procedure PersistLibraryIndex(Whole: Boolean = True);
    procedure SaveTick(Sender: TObject);
    procedure DropGathered;
    function EntryPicture(const Entry: TLibraryEntry): TGPImage;
    procedure BrowseLibraryPage(Mode:TLibraryMode;const Search:string;Offset:Integer);
    procedure CoreLibraryAction(Code:Integer);
    procedure QueueIndexedDownload(const Entry:TLibraryEntry);
    function QueueStalkerMovie(const Directory:string):Boolean;
    procedure QueueStalkerDownload(const Directory,Portal,MAC,Command,Title,ItemKey,Scope,Category,Ext:string;
      const Options:TArray<string>);
    procedure ConfigureSourceConnections;
    procedure ConfigureDownloadRate;
    procedure ConfigureStalkerDevice;
    procedure ConfigureEPGMapping;
    procedure ImportExtraEPG;
    procedure CorrectMetadataMatch;
    procedure ShowMetadataExtras;
    procedure ExportCompleteLibrary;
    procedure RestoreCompleteLibrary;
  private
    FAccountBoundScope: string;
    FAccountBindingFailed: Boolean;
    FSubscriptionMonitor: TIPTVSubscriptionMonitor;
    procedure ScheduleSelectedRecording;
    procedure ChooseLibraryEntryAction(const Entry:TLibraryEntry);
    procedure SyncCurrentLibrary(Quiet:Boolean=False);
    procedure ChangeLibraryUser;
    procedure OpenLibraryEntryLegacy(const Entry:TLibraryEntry);
    procedure IndexSeriesEpisodes(const Content,Title,TitleKey,Category,Scope,Portal,MAC,Stamp,ProviderSeriesKey:string;IsXtream:Boolean;const Poster:string);
    procedure RequestSelectedMetadata(Channel:TIPTVChannel);
    procedure ProbeChannels(const Channels: TArray<TIPTVChannel>);
    procedure LibraryActionClick(Sender: TObject);
    procedure LibraryToolsKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    procedure PollSubscriptionHealth;
    function SavedLibraryScopes: TArray<string>;
    function LibraryProfileInfo(const Scope: string; out ID, DisplayName: string): Boolean;
    procedure ShowCachedCollection(Mode: TLibraryMode);
    procedure OpenLibraryEntry(const Entry: TLibraryEntry; const StillCurrent:TFunc<Boolean>=nil; const OnDispatched:TProc<Boolean>=nil);
    procedure PendingLibraryTick(Sender: TObject);
    procedure StartOfflineWorker;
    procedure OfflineRetryTick(Sender: TObject);
    procedure ShowOfflineManager;
    procedure OfflineAction(const Row: TQueueStatus; const Entry: TLibraryEntry; Action: Integer);
    procedure LibraryEntryAction(const Entry: TLibraryEntry; Choice: Integer);
    procedure FindQueued(const Rows: TArray<TQueueStatus>; const Done: TProc<TArray<TLibraryEntry>>);
    function OpenProfileID(out Kind: Integer): string;
    function OpenPage(Tool: Integer): Boolean;
    procedure RefreshPage;
    procedure AskLatest;
    procedure AskLatestPages(First, Last: Integer);
    procedure KeepTitles(const Scope, Portal, MAC: string; const Found: TArray<TLibraryEntry>; const Items: TArray<TIPTVCatalogItem>);
    procedure AskPicture(const Entry: TLibraryEntry);
    procedure TransferSourceCollection(const Path:string;Importing,ApplyPositions:Boolean);
    procedure ChooseArchiveProgramme(RequestIfMissing: Boolean = True);
    procedure BrowseStalkerArchive;
    procedure AddSelectedMultiview;
    function OpenStalkerArchive(StartUTC,EndUTC:Int64):Boolean;
    function OpenXtreamArchive(StartUTC,EndUTC:Int64;Offset:Integer;Legacy:Boolean):Boolean;
    procedure CompleteGuideRequest(const ID: string; FullSchedule, Success: Boolean);
    procedure ConfigureMetadata;
    procedure ShowChannelGuide(Provider: Boolean);
    procedure LoadGuideAsync(const DataOrPath: string; FromFile: Boolean);
    procedure SetConnecting(Value: Boolean);
    procedure DragWindowSurface(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);

    procedure ShowConnectionHub(Value: Boolean);
    procedure ApplyPendingProfileAction(Sender: TObject);
    procedure LoadPortalProfile(const Source: string = '');
    procedure SavePortalProfile;
    procedure ConnectSavedProfile(const ID: string);
    function BlankAddressText: string;
    function EditLockedProfile(Store: TAppSettings; const ID: string): string;
    procedure NewPortalProfile(Sender: TObject);
    procedure ShowProfileConnectionSettings(Sender: TObject);
    procedure LoadDefaultStreams;
    procedure ParseM3UContent(const AContent: string);
    procedure ParseM3UFile(const AFileName: string);
    procedure DownloadAndParseM3U(const AUrl: string; Refresh: Boolean = False);
    procedure RebuildCategories(FirstIndex: Integer = 0);
    procedure FilterChannels(FirstIndex: Integer = 0);
    procedure UpdateChannelInfoPanel;
    procedure LoadFavorites(FirstIndex: Integer = 0);
    procedure SaveFavorites(Channel: TIPTVChannel);
    function GetIniPath: string;
    function ViewerHistorySection:string;
    function SelectedChannel: TIPTVChannel;
    function ScrollAnchorKey(Item: TIPTVChannel): string;
    function FindScrollAnchor(Anchor: TIPTVChannel; const Key: string; Fallback: Integer): Integer;
  protected
    procedure CreateWnd; override;
  protected
    procedure DoShow; override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint): Boolean; override;
  public
    procedure AfterConstruction; override;
    procedure SelectConnectionSource(Kind: Integer);
    procedure OpenSourcePicker;
    procedure OpenProgrammeGuide;
    procedure GuideAnswerTimeout(Sender: TObject);
    procedure OpenConnectionSource(Kind: Integer);
    function OpenSavedProfiles(Automatic: Boolean; const SourceType: string = ''): Boolean;
    function KeepOpenDuringPlayback: Boolean;
    // The channel before or after the one being watched, in the list it was
    // chosen from. The name shows at once, it plays when the presses pause.
    function StepChannel(Delta: Integer): Boolean;
    procedure PlayStep(Sender: TObject);
    procedure NoteLiveChannel(Ch: TIPTVChannel);
    function LiveByLink(const Link: string): TIPTVChannel;
    // Commands use the existing menus and dialogs; the catalog renderer is unchanged.
    procedure ShowLibraryActions(Sender: TObject);
    class procedure AddLibraryActionItems(Root: TMenuItem; OnClick: TNotifyEvent; GroupLive: Boolean);
    procedure RunLibraryAction(Code: Integer);
    function DownloadPlayingStalker(const Portal,MAC,Command,Title,ItemKey,Scope,Category:string):Boolean;
    {$IFDEF QA_HOOK}function QAState: string;{$ENDIF}
    function PermitPolicyCategory(const Scope,Category:string):Boolean;
    function LibrarySourceKey:string;
    function VerifiedLibraryScopes:TArray<string>;
    procedure QueryCachedLibrary(const Scopes:TArray<string>; const Search:string;
      Mode:TLibraryMode; const OnResult:TProc<TLibraryResult>; Offset:Integer=0);
    function PlayIndexedItem(const Entry:TLibraryEntry):Boolean;
    procedure OpenIndexedLibraryEntry(const Entry:TLibraryEntry; const StillCurrent:TFunc<Boolean>=nil; const OnDispatched:TProc<Boolean>=nil);
    procedure LoadMoreRadio;
    procedure RequestSubscription(const OnResult:TProc<TSubscription,Integer>);
    function ExportCurrentCollection(const Path:string):Boolean;
    function ImportCurrentCollection(const Path:string; ApplyPositions:Boolean):Boolean;
    function QueueSelection(const Directory:string; Authorized:Boolean):string;
    function OfflineQueue:IOfflineQueue;
    procedure DownloadSelection(const Directory:string; Authorized:Boolean;
      const Pause:TFunc<Boolean>; const OnResult:TProc<TOfflineResult,string>);
    function SetPolicyPIN(const OldPIN, NewPIN: string): Boolean;
    function UnlockPolicy(const PIN: string): Boolean;
    procedure RelockPolicy;
    function SetCategoryPolicy(const Kind, CategoryID, PIN: string;
      Hidden, Value: Boolean): Boolean;
    function PlayArchiveForSelection(StartUTC,EndUTC: Int64;
      ServerOffsetMinutes: Integer; LegacyXtream: Boolean = False): Boolean;
  private
    FHubRail: TChoiceRail;
    FMoreButton: TPlayerTextButton;
    FHubHeading: THeading;
    FTyped: array[0..4, 0..1] of string; // address and name of each source, kept apart
    FHubCards: array[0..2] of TPageCard; // address, account, remember
    FSampleTiles: array[0..3] of TGlyphTile;
    FHubSized: Boolean; // the window is as small as the connect page
    FLibraryBounds: TRect;
    FLibraryMaximized: Boolean;
    FLibraryMinimum: TPoint;
    procedure PlaceSearchField;
    procedure ShowMore(Sender: TObject);
    procedure MoreClick(Sender: TObject);
    procedure FitWindow;
    procedure PlaySample(Sender: TObject);
    procedure ChooseSource(Sender: TObject);
    function SourceRadio(Index: Integer): TRadioButton;
  protected
    procedure AlignControls(AControl: TControl; var Rect: TRect); override;
  end;

var
  FrmIPTV: TFrmIPTV;

implementation

uses SheetWindow, System.JSON, System.Character, System.SyncObjs, Winapi.Dwmapi, PlayerPaths, PlayerMenu, PlayerDialogs, PremiumIcons, IconSets, SettingsCards, System.Net.URLClient, PlayerLanguage, MainForm, System.Net.HttpClient, System.NetEncoding, System.DateUtils, System.IOUtils, System.RegularExpressions, System.Math, System.Hash, IPTVArtworkCodec, IPTVLibraryRuntime, IPTVProviders, IPTVPlaybackCore, IPTVMediaJobs, IPTVLibraryBackup, IPTVUserStateQueue, IPTVEPGStore, IPTVSQLite, IPTVXtream, IPTVProviderSettings, IPTVSourceCollection, IPTVCatalogController, IPTVSubsystem, IPTVResourceBudget, HTTPReceiveAdapter, MediaWorkCoordinator, IPTVChannelVariants, IPTVGuideSources;

{$R *.dfm}

const
  NavSmall = 78;   // the rail alone
  GroupPitch = 34;
  NavWide = 308;   // the rail and the groups of a section
  SectionKinds: array[1..3] of string = ('Live TV', 'Movies / VOD', 'Series');
  RailNames: array[0..4] of string = ('Home', 'Live TV', 'Movies', 'Series', 'Favorites');
  SectionGlyphs: array[0..4] of TUiGlyph = (ugHome, ugTV, ugFilm, ugMovies, ugHeart);
  // The tools under the sections, each one a press away instead of in a menu.
  RailTools: array[0..2] of record Name: string; Glyph: TUiGlyph; Code: Integer; end = (
    (Name: 'History'; Glyph: ugHistory; Code: 34),
    (Name: 'Downloads'; Glyph: ugDownload; Code: 11),
    (Name: 'Latest'; Glyph: ugLatest; Code: 4));
  AccountPage = 3; // after the tools: the account at the foot of the rail
  SourceGlyphs: array[0..4] of TUiGlyph = (ugServer, ugRouter, ugGlobe, ugFolder, ugPlay);

type
  TSample = record Name, Note, Address: string; Glyph: TUiGlyph; end;

const
  SourceNames: array[0..4] of string = ('Xtream Codes', 'Stalker / MAC', 'M3U playlist URL', 'Local playlist', 'Playback samples');
  SourceNotes: array[0..4] of string = ('Server and account', 'Portal and MAC address', 'A link to your channels',
    'A file on your computer', 'Try it without an account');
  SourceHelp: array[0..4] of string = ('Enter the details your provider sent you.',
    'Enter the portal address and the MAC address of your account.', 'Paste the link of your playlist.',
    'Choose an .m3u or .m3u8 file on your computer.', 'Free streams for checking playback. Press one to play it.');
  AddressNotes: array[0..4] of string = ('From the message of your provider.', 'From the message of your provider.',
    'It usually ends with .m3u or .m3u8.', 'Kept where it is, only read.', '');
  AccountNames: array[0..4] of string = ('Account', 'MAC address', 'Name', 'Or drop it here', '');
  AccountNotes: array[0..4] of string = ('The name and the password you were given.', 'The one registered with your provider.',
    'Optional: how it is called in your profiles.', 'Drag the file onto this window and it opens.', '');
  AccountGlyphs: array[0..4] of TUiGlyph = (ugPerson, ugChip, ugEdit, ugOpen, ugPlay);
  Samples: array[0..3] of TSample = (
    (Name: 'Big Buck Bunny'; Note: 'Film, several qualities'; Address: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8'; Glyph: ugFilm),
    (Name: 'Tears of Steel'; Note: 'Film, several languages'; Address: 'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8'; Glyph: ugMovies),
    (Name: 'Apple BipBop'; Note: 'Picture and sound test'; Address: 'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8'; Glyph: ugCaptions),
    (Name: 'Akamai Live'; Note: 'Live stream'; Address: 'https://cph-p2p-msl.akamaized.net/hls/live/2000341/test/master.m3u8'; Glyph: ugLive));


{$IFDEF QA_HOOK}var QAWheelLog: string;{$ENDIF}

function ClassifyMediaKind(Ch: TIPTVChannel): string; forward;
function DownloadPolicyGuard(const Scope, Category: string): TFunc<Boolean>; forward;
function IPTVText(const English,Arabic:string):string; forward;

{$I IPTVCatalogView.inc}
{$I IPTVCatalogFlyout.inc}
function LibraryDownloadResolver(const Expected:TLibraryEntry):TFunc<string>; forward;

function StudioFade(A, B: TColor; Fraction: Double): TColor;
var
  CA, CB: Cardinal;
  R, G, Bl: Byte;
begin
  CA := Cardinal(ColorToRGB(A));
  CB := Cardinal(ColorToRGB(B));
  Fraction := EnsureRange(Fraction,0.0,1.0);
  R := Round((CA and $FF) + ((CB and $FF) - (CA and $FF))*Fraction);
  G := Round(((CA shr 8) and $FF) + (((CB shr 8) and $FF) -
    ((CA shr 8) and $FF))*Fraction);
  Bl := Round(((CA shr 16) and $FF) + (((CB shr 16) and $FF) -
    ((CA shr 16) and $FF))*Fraction);
  Result := TColor(RGB(R,G,Bl));
end;

{ TIPTVStudioSurface }

destructor TA23CardRaster.Destroy;
begin
  Bitmap.Free;
  inherited;
end;

constructor TIPTVStudioSurface.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FHost := TFrmIPTV(AOwner);
  ControlStyle := ControlStyle + [csOpaque, csClickEvents, csCaptureMouse];
  DoubleBuffered := False; // one retained bitmap, same as approved Lab
  ParentDoubleBuffered := False;
  Color := DP_COLOR_SURFACE;
  TabStop := True;
  FBuffer := TBitmap.Create;
  FBuffer.PixelFormat := pf32bit;
  FPosterCache := TObjectDictionary<string,TGPBitmap>.Create([doOwnsValues]);
  FLooks := TDictionary<string,TArtLook>.Create;
  FPosterLight := PlayerLightTheme;
  FCardRasterEnabled := False;
  if FCardRasterEnabled then
  begin
    FCardRasters := TObjectDictionary<string, TA23CardRaster>.Create([doOwnsValues]);
    FCardRasterSeen := TDictionary<string, UInt64>.Create;
  end;
  FPath := TGPGraphicsPath.Create;
  FClipPath := TGPGraphicsPath.Create;
  FBrush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_BG));
  FPen := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), 1);
  FNav.Reset(NavSmall);
  FTabPill.Reset(0);
  FHoverTab := -1;
  FPill.Reset(0);
  FNavGoal := NavSmall;
  FShelfSeen := -1;
  FHomeStale := True;
  FHoverShelf := -1;
  FHoverBanner := -1;
  FAccordion.Reset(0);
  FAccordionGoal := 0;
  FReflow.Reset(1);
  FColumns := 4;
  FReflowFromColumns := 4;
  FReflowOldRows := 1;
  FReflowNewRows := 1;
  FA19Enabled := False;
  FA19Motion := TA19SlotMotion.Create;
  FA19Reverse := False;
  FA21Start := 0;
  FA21Target := 1;
  FA19DurationMs := 0;
  FA19PendingScroll := 0;
  FLayoutReady := False;
  FHoverNav := -1;
  FHoverCard := -1;
  FHoverCategory := -1;
  FHoverFilter := -1;
  FHoverArrow := -1;
  FPressedArrow := -1;
  FClock := TTimer.Create(Self);
  FClock.Interval := 16;
  FClock.Enabled := False;
  FClock.OnTimer := ClockTick;
  FCategoryEdit := TEdit.Create(Self);
  FCategoryEdit.Parent := Self;
  FCategoryEdit.BorderStyle := bsNone;
  FCategoryEdit.Color := DP_COLOR_ELEVATED;
  FCategoryEdit.Font.Color := DP_COLOR_TEXT;
  FCategoryEdit.Font.Name := PlayerUIFont;
  FCategoryEdit.TextHint := Translate('Search');
  if PlayerIsArabic then FCategoryEdit.BiDiMode := bdRightToLeft;
  FCategoryEdit.OnChange := CategoryChanged;
  FCategoryEdit.OnExit := CategoryInputExit;
  FCategoryEdit.Visible := False;
  FSortMenu := TMenuItem.Create(Self);
  FQualityMenu := TMenuItem.Create(Self);
  FHoverTool := -1;
  FPageTool := -1;
  FBackTool := -1;
end;

destructor TIPTVStudioSurface.Destroy;
begin
  FreeAndNil(FFrost);
  FreeAndNil(FMorph);
  Stop;
  if PlayerMenuShows(FSortMenu) or PlayerMenuShows(FQualityMenu) then
    ClosePlayerMenus;
  FPen.Free;
  FBrush.Free;
  FPath.Free;
  FClipPath.Free;
  FA19Motion.Free;
  FCardRasterSeen.Free;
  FCardRasters.Free;
  FPosterCache.Free;
  FLooks.Free;
  FBuffer.Free;
  inherited Destroy;
end;

procedure TIPTVStudioSurface.Stop;
begin
  FStopping := True;
  if Assigned(FClock) then FClock.Enabled := False;
  if Assigned(FA19Motion) then FA19Motion.FlushLog;
  FlushCardRasterStats;
end;

function TIPTVStudioSurface.S(N: Integer): Integer;
begin
  Result := MulDiv(N, CurrentPPI, 96);
end;

function TIPTVStudioSurface.SideRect: TRect;
begin
  Result := Side(ClientRect,S(8),S(4),S(Round(FNav.Value)),ClientHeight-S(12));
end;

// A box measured from the leading edge of Host, mirrored for Arabic.
function TIPTVStudioSurface.Side(const Host: TRect; Near, Top, W, H: Integer): TRect;
begin
  Result := Bounds(Host.Left+Near,Host.Top+Top,W,H);
  if PlayerIsArabic then Result := Bounds(Host.Right-Near-W,Host.Top+Top,W,H);
end;

function TIPTVStudioSurface.HasGroups: Boolean;
begin
  Result := (FHost.FSection in [1,2,3]) and (FPageTool<0);
end;

procedure TIPTVStudioSurface.SlideTab(Goal: Integer);
begin
  FTabPill.MoveTo(Goal,GetTickCount64,200);
  FClock.Enabled := True;
end;

// The groups stand beside the rail only where a section has any.
procedure TIPTVStudioSurface.SettleNav;
begin
  var Target := IfThen(HasGroups and not FHost.FNavigationCollapsed,NavWide,NavSmall);
  if FPillGoal<>FHost.FSection*100 then
  begin
    FPillGoal := FHost.FSection*100;
    FPill.Reset(FPillGoal); // taken at once, as in the settings: nothing trails behind
    Invalidate;
  end;
  if FNavGoal=Target then Exit;
  FNavGoal := Target;
  // Another section stands there at once: nothing travels,
  // so the change is as quick with a hundred thousand titles as with ten.
  if not Visible or not FNavSlides then
  begin
    FNav.Reset(Target);
    if Visible then begin FColumnCommitDue := 0; FClock.Enabled := True; end;
    Exit;
  end;
  // Pressed again on the way, it turns where it is and keeps its flow.
  if FNav.Active then FNav.TurnTo(Target,NavClock)
  else FNav.MoveTo(Target,NavClock,285);
  FClock.Interval := 10;
  FClock.Enabled := True;
end;

function TIPTVStudioSurface.RailRect: TRect;
begin
  var Whole := SideRect;
  Result := Side(Whole,0,0,Min(Whole.Width,S(NavSmall)),Whole.Height);
end;

function TIPTVStudioSurface.HeaderTop: Integer;
begin
  Result := MainRect.Top+S(4);
end;

function TIPTVStudioSurface.DetailsShown: Boolean;
begin
  // On Home a card plays at once: nothing to choose, nothing to show below.
  Result := (FHost.FFilteredChannels.Count>0) and (FHost.FSection<>0);
end;

function TIPTVStudioSurface.MainRect: TRect;
begin
  var Nav := SideRect;
  Result := Rect(Nav.Right+S(16),Nav.Top,ClientWidth-S(16),Nav.Bottom);
  if PlayerIsArabic then Result := Rect(S(16),Nav.Top,Nav.Left-S(16),Nav.Bottom);
  if Result.Right < Result.Left then Result.Right := Result.Left;
end;

function TIPTVStudioSurface.NavTravel: Double;
begin
  Result := EnsureRange((FNav.Value-NavSmall)/(NavWide-NavSmall),0.0,1.0);
end;

function TIPTVStudioSurface.NavClock: UInt64;
begin
  Result := UInt64(TStopwatch.GetTimeStamp*1000 div TStopwatch.Frequency);
end;

function TIPTVStudioSurface.CategoryHeight: Integer;
begin
  Result := 0;
  if HasGroups or (FNav.Value>NavSmall+1) then Result := CategoryRect.Height;
end;

function TIPTVStudioSurface.WordWidth(const Value: string): Integer;
begin
  FBuffer.Canvas.Font.Name := PlayerUIFont;
  FBuffer.Canvas.Font.Size := 9;
  FBuffer.Canvas.Font.Style := [];
  Result := FBuffer.Canvas.TextWidth(Value)+S(2);
end;

// Wide enough for a word beside each tool.
function TIPTVStudioSurface.RoomyTools: Boolean;
begin
  Result := MainRect.Width>=S(560);
end;

function TIPTVStudioSurface.FilterName(Index: Integer): string;
begin
  if Index=0 then Result := Translate('Sort')
  else if FHost.FRatingMode then Result := Translate('Rating')
  else Result := Translate('Quality');
end;

function TIPTVStudioSurface.FilterValue(Index: Integer): string;
begin
  var Target := FHost.FSort;
  if Index=1 then Target := FHost.FQuality;
  Result := '';
  if (Target=nil) or (Target.ItemIndex<0) or (Target.ItemIndex>=Target.Items.Count) then Exit;
  Result := Target.Items[Target.ItemIndex];
  if (Index=1) and (Target.ItemIndex=0) then Result := Translate('All');
end;

function TIPTVStudioSurface.ToggleRect: TRect;
begin
  if not HasGroups then Exit(TRect.Empty);
  var M := MainRect;
  Result := Side(M,0,HeaderTop-M.Top+S(52),S(36),S(34));
  if RoomyTools then Result := Side(M,0,HeaderTop-M.Top+S(52),S(46)+WordWidth(Translate('Categories')),S(34));
end;

// The button travels with the side. Pressed again without moving the pointer,
// it is still the one that is meant, wherever it is by now.
function TIPTVStudioSurface.OnToggle(X, Y: Integer): Boolean;
begin
  Result := PtInRect(ToggleRect,Point(X,Y)) or HasGroups and
    (Abs(X-FToggleSpot.X)<=S(5)) and (Abs(Y-FToggleSpot.Y)<=S(5)) and (FNav.Active or (GetTickCount64-FToggleTick<500));
end;

function TIPTVStudioSurface.NavRect(I: Integer): TRect;
begin
  var Rail := RailRect;
  Result := Rect(Rail.Left+S(8),Rail.Top+S(8+I*64),Rail.Right-S(8),Rail.Top+S(8+I*64+60));
end;

// Empty where the rail is too short for it.
function TIPTVStudioSurface.ToolRect(I: Integer): TRect;
begin
  Result := NavRect(5+I);
  Result.Offset(0,S(13));
  if Result.Bottom>ProfileRect.Top-S(6) then Result := TRect.Empty;
end;

function TIPTVStudioSurface.ToolAt(const Spot: TPoint): Integer;
begin
  for Result := 0 to High(RailTools) do if PtInRect(ToolRect(Result),Spot) then Exit;
  Result := -1;
end;

// The groups keep their full width; the side only uncovers them.
function TIPTVStudioSurface.CategoryRect: TRect;
begin
  Result := Side(SideRect,S(NavSmall),0,S(NavWide-NavSmall),SideRect.Height);
end;

function TIPTVStudioSurface.DetailsRect: TRect;
begin
  Result := MainRect;
  Result.Top := Result.Bottom;
  if DetailsShown then Result.Top := Max(HeaderTop+S(130),Result.Bottom-S(76));
end;

function TIPTVStudioSurface.GridRect: TRect;
begin
  if FHost.FSection=0 then Exit(HomeCards);
  var M := MainRect;
  Result := Rect(M.Left,HeaderTop+S(102),M.Right-S(12),DetailsRect.Top-S(12));
  if PlayerIsArabic then Result := Rect(M.Left+S(12),Result.Top,M.Right,Result.Bottom);
end;

function TIPTVStudioSurface.HomeCards: TRect;
begin
  FlowHome;
  Result := FHomeGrid;
end;

// Home from top to bottom: what to go on with, the three libraries, the
// recent titles, then something to start with. Only what has content.
procedure TIPTVStudioSurface.FlowHome;
begin
  var M := MainRect;
  var Y := HeaderTop+S(56);
  var Bottom := DetailsRect.Top-S(12);
  FHomeHero := TRect.Empty;
  FHomeBanner := TRect.Empty;
  FHomeTabs := TRect.Empty;
  if Finding then
  begin
    FHomeGrid := Rect(M.Left,Y,M.Right,Bottom);
    FHomeShelf := TRect.Empty;
    Exit;
  end;
  if Assigned(FHost.FFeaturedChannel) or HomeComing then
  begin
    FHomeHero := Rect(M.Left,Y,M.Right,Y+S(128));
    Inc(Y,S(140));
  end;
  FHomeBanner := Rect(M.Left,Y,M.Right,Y+S(76));
  Inc(Y,S(92));
  FHomeGrid := Rect(M.Left,Y,M.Right,Y);
  FHomeShelf := TRect.Empty;
  if (HomeAmount>0) or FHost.FHomeFavoritesOnly then
  begin
    FHomeTabs := Rect(M.Left,Y,M.Right,Y+S(34));
    Inc(Y,S(46));
    // One row leaves room for the suggestions; otherwise all of it.
    var Rows := Bottom;
    if (Bottom-Y>=S(112+14+34+134)) and ((FShelf<>nil) or ShelfComing) then
    begin
      Rows := Y+S(112);
      var Cols := EnsureRange(Round((M.Width+S(14))/(S(286)+S(14))),1,12);
      if (HomeAmount>Cols) and (Bottom-Y>=S(2*112+2*14+34+134)) then Inc(Rows,S(112+14));
    end;
    FHomeGrid := Rect(M.Left,Y,M.Right,Max(Y,Rows));
    Y := FHomeGrid.Bottom+S(14);
  end;
  if ((FShelf<>nil) or ShelfComing) and (Bottom-Y>=S(34+134)) then FHomeShelf := Rect(M.Left,Y,M.Right,Bottom);
end;

// The channels are still being read: their place is kept, so nothing moves later.
function TIPTVStudioSurface.ShelfComing: Boolean;
begin
  Result := (FShelf=nil) and (FHost.FChannels.Count=0) and (FHost.FCachePreparing or (FHost.FRequest<>nil));
end;

// The history of this source is being asked for and there was one last time.
function TIPTVStudioSurface.HomeComing: Boolean;
begin
  Result := (FHost.FSection=0) and (FHost.FHomeShape>1) and (FHost.FHomeAnswered<>FHost.FKeptFor) and
    (FHost.FKeptFor=FHost.CurrentSourceKey) and (FHost.FFeaturedChannel=nil) and not FHost.FHomeFavoritesOnly and
    not Finding and (GetTickCount64-FHost.FHomeAskedAt<10000);
end;

function TIPTVStudioSurface.HomeAmount: Integer;
begin
  Result := FHost.FFilteredChannels.Count;
  if HomeComing then Result := FHost.FHomeShape div 2;
end;

// The titles of this section are on their way.
function TIPTVStudioSurface.GridComing: Boolean;
begin
  if (FHost.FFilteredChannels.Count>0) or ((FHost.FSection=0) and not Finding) then Exit(False);
  Result := (FHost.FRequest<>nil) or FHost.FCachePreparing or FHost.FIndexedCounting;
  var State := spsIdle;
  var Key := FHost.ActiveStalkerPageKey;
  if (FHost.FSection in [2,3]) and (FHost.FStalkerPortal<>'') and (Key<>'') and
     FHost.FStalkerPageStates.TryGetValue(Key,State) and (State<>spsReady) then Result := State<>spsFailed;
end;

function TIPTVStudioSurface.Finding: Boolean;
begin
  Result := (FHost.FSection=0) and (Trim(FHost.edtSearch.Text)<>'');
end;

procedure TIPTVStudioSurface.CollectHome;
begin
  if not FHomeStale and (FShelfSeen=FHost.FChannels.Count) then Exit;
  FHomeStale := False;
  FShelfSeen := FHost.FChannels.Count;
  FShelf := nil;
  // Live channels with a picture first; a very long list is only looked into.
  var Plain: TArray<Integer> := nil;
  for var I := 0 to Min(FShelfSeen,4000)-1 do
  begin
    var Channel := FHost.FChannels[I];
    if not SameText(ClassifyMediaKind(Channel),'Live TV') or not FHost.ChannelPermitted(Channel) then Continue;
    if Channel.LogoUrl<>'' then FShelf := FShelf+[I]
    else if Length(Plain)<24 then Plain := Plain+[I];
    if Length(FShelf)>=24 then Break;
  end;
  if Length(FShelf)<24 then FShelf := FShelf+Plain;
  for var Kind := 1 to 3 do FHomeCounts[Kind] := 0;
  for var Pair in FHost.FSectionGroups do
    for var Kind := 1 to 3 do
      if StartsText(SectionKinds[Kind]+#9,Pair.Key) then Inc(FHomeCounts[Kind],Pair.Value);
  if (FHomeCounts[1]=0) and ShelfComing then FHomeCounts[1] := FHost.FLiveKept;
  // A portal hands its films and series out page by page: the pages opened so
  // far are not the library. Its own total, or no number at all.
  if FHost.FIndexedAvailable or (FHost.FStalkerPortal='') then Exit;
  FHomeCounts[2] := FHost.FPortalMovieTotal;
  FHomeCounts[3] := FHost.FPortalSeriesTotal;
end;

function TIPTVStudioSurface.BannerCard(Index: Integer): TRect;
begin
  if FHomeBanner.IsEmpty then Exit(TRect.Empty);
  var Gap := S(12);
  var W := (FHomeBanner.Width-2*Gap) div 3;
  Result := Side(FHomeBanner,Index*(W+Gap),0,W,FHomeBanner.Height);
end;

function TIPTVStudioSurface.ShelfCard(Index: Integer): TRect;
begin
  Result := TRect.Empty;
  if FHomeShelf.IsEmpty then Exit;
  // The cards take the whole width: no loose strip after the last one.
  var Gap := S(14);
  var Cols := Max(1,Round((FHomeShelf.Width+Gap)/(S(192)+Gap)));
  var W := (FHomeShelf.Width-(Cols-1)*Gap) div Cols;
  var Row := Index div Cols;
  var Room := FHomeShelf.Height-S(34);
  var Rows := Max(1,(Room+Gap) div (S(150)+Gap));
  if Row>=Rows then Exit;
  var H := Min(MulDiv(W-S(12),9,16)+S(42),(Room-(Rows-1)*Gap) div Rows); // the shape of a channel picture
  var Top := S(34)+Row*(H+Gap);
  Result := Side(FHomeShelf,(Index mod Cols)*(W+Gap),Top,W,H);
end;

function TIPTVStudioSurface.ShelfAt(const P: TPoint): Integer;
begin
  if (FHost.FSection=0) and not FHomeShelf.IsEmpty then
    for Result := 0 to High(FShelf) do
      if PtInRect(ShelfCard(Result),P) then Exit;
  Result := -1;
end;

function TIPTVStudioSurface.HomeHeroRect: TRect;
begin
  FlowHome;
  Result := FHomeHero;
end;

// The whole card goes on with it.
function TIPTVStudioSurface.HomeContinueRect: TRect;
begin
  Result := HomeHeroRect;
end;

function TIPTVStudioSurface.HomeHeroArtRect: TRect;
begin
  var Hero := HomeHeroRect;
  var High_ := Hero.Height-S(28);
  var Wide := High_*16 div 9;
  var Poster := Odd(FHost.FHomeShape+1);
  if Assigned(FHost.FFeaturedChannel) then Poster := not SameText(ClassifyMediaKind(FHost.FFeaturedChannel),'Live TV');
  if Poster then Wide := High_*2 div 3;
  Result := Side(Hero,S(14),S(14),Wide,High_);
end;

function TIPTVStudioSurface.HomeTabCaption(Favorites: Boolean): string;
begin
  if Favorites then Result := Translate('Favorites') else Result := Translate('Recently viewed');
end;

function TIPTVStudioSurface.HomeTabRect(Favorites: Boolean): TRect;
begin
  FlowHome;
  if FHomeTabs.IsEmpty then Exit(TRect.Empty);
  // As wide as the words in this language.
  var Key := HomeTabCaption(False)+HomeTabCaption(True)+IntToStr(CurrentPPI);
  if Key<>FTabKey then
  begin
    FTabKey := Key;
    FBuffer.Canvas.Font.Name := PlayerUIFont;
    FBuffer.Canvas.Font.Size := 9;
    FBuffer.Canvas.Font.Style := [fsBold];
    for var Mode := 0 to 1 do FTabWide[Mode] := FBuffer.Canvas.TextWidth(HomeTabCaption(Mode=1))+S(54);
  end;
  if Favorites then Result := Side(FHomeTabs,FTabWide[0]+S(8),0,FTabWide[1],S(34))
  else Result := Side(FHomeTabs,0,0,FTabWide[0],S(34));
end;

function TIPTVStudioSurface.RowFlowEnabled: Boolean;
begin
  Result := Assigned(FHost.FLibraryGrid) and FHost.FLibraryGrid.Visible and
    (FHost.FSection in [1,2,3]);
end;

function TIPTVStudioSurface.LiveColumns: Integer;
begin
  var Gap := S(14);
  var OpenWidth := GridRect.Width+SideRect.Width-S(NavWide);
  // Same card size as Home (192 px): the nearest column count to that width.
  Result := Max(1,Round((OpenWidth+Gap)/(S(192)+Gap)));
end;

function TIPTVStudioSurface.RowFlowHeightFor(W: Integer): Integer;
begin
  // The picture keeps one shape at every card width (channel 16:9, poster
  // 2:3); only the caption band below it is fixed.
  if FHost.FSection in [2,3] then Result := S(2)+CS(36,W)+MulDiv(W,3,2)
  else Result := Max(1,MulDiv(W-S(12),9,16)+S(6)+CS(36,W));
end;

function TIPTVStudioSurface.RowFlowWidthFor(H: Integer): Integer;
begin
  Result := S(192);
  // The caption grows with the width it leaves: settled in a few rounds.
  for var Round_ := 1 to IfThen(FHost.FCardsInRow>0,6,1) do
    if FHost.FSection in [2,3] then Result := MulDiv(Max(1,H-S(2)-CS(36,Result)),2,3)
    else Result := MulDiv(Max(1,H-S(6)-CS(36,Result)),16,9)+S(12);
end;

function TIPTVStudioSurface.RowFlowLayoutFor(Avail: Integer): TRowFlowLayout;
var Gap, Target, VH, Rows: Integer;
begin
  // Owner layout: whole rows only (at least two, never a cut row at rest),
  // cards never larger than the Home card, and the width used by the cards
  // and their gaps instead of empty strips at the sides.
  Gap := S(14);
  Target := S(192);
  Avail := Max(1,Avail);
  // A small reserve under the last row keeps rounding, the hover lift and
  // the poster caption fully inside the grid (no cut at the bottom).
  VH := Max(1,GridRect.Height-S(12));
  if FHost.FCardsInRow>0 then
  begin
    // The viewer's own number: the cards share the width, and are only held
    // back so that whole rows stand in the view and nothing hangs below it.
    Result.Cols := Max(1,Min(FHost.FCardsInRow,(Avail+Gap) div (S(96)+Gap))); // never too small to read
    Result.W := Max(S(56),(Avail-(Result.Cols-1)*Gap) div Result.Cols);
    Result.H := RowFlowHeightFor(Result.W);
    var Fits := (VH+Gap)/(Result.H+Gap);
    Rows := Max(1,Floor(Fits));
    if Frac(Fits)>IfThen(Rows=1,30,45)/100 then Rows := Max(1,Ceil(Fits));
    var Most := (VH-(Rows-1)*Gap) div Rows;
    if Result.H>Most then
    begin
      Result.W := Min(Result.W,Max(S(56),RowFlowWidthFor(Most)));
      Result.H := Min(Most,RowFlowHeightFor(Result.W));
    end;
    Result.ColGap := Gap;
    if Result.Cols>1 then
      Result.ColGap := Max(Gap,Min(S(64),(Avail-Result.Cols*Result.W) div (Result.Cols-1)));
    // What is left over goes between the rows, not into half a row below.
    Result.RowGap := Max(Gap,(VH+S(12)-Rows*Result.H) div Rows);
    Exit;
  end;
  // Nearest whole number of Home-size rows (at least two); cards may grow a
  // little (12%) or shrink so those rows fill the height exactly.
  Rows := Max(2,Round((VH+Gap)/Max(1,RowFlowHeightFor(Target)+Gap)));
  // Tall posters in a short window: fewer whole rows rather than tiny
  // posters or a cut row.
  while (Rows > 1) and (RowFlowWidthFor((VH-(Rows-1)*Gap) div Rows) < S(110)) do Dec(Rows);
  Result.W := Min(MulDiv(Target,112,100),RowFlowWidthFor((VH-(Rows-1)*Gap) div Rows));
  Result.W := Max(S(96),Result.W);
  Result.Cols := Max(1,Round((Avail+Gap)/(Result.W+Gap)));
  if Result.Cols*Result.W+(Result.Cols-1)*Gap > Avail then
    Result.W := Max(S(80),(Avail-(Result.Cols-1)*Gap) div Result.Cols);
  // Rather one more card a little smaller than wide holes between them.
  var High_ := RowFlowHeightFor(Result.W);
  if FHost.FSection in [2,3] then
    // Posters keep their height and become a little wider instead.
    Result.W := EnsureRange((Avail-(Result.Cols-1)*Gap) div Result.Cols,Result.W,MulDiv(Result.W,115,100))
  else if (Result.Cols > 1) and ((Avail-Result.Cols*Result.W) div (Result.Cols-1) > S(24)) then
  begin
    var Slim := (Avail-Result.Cols*Gap) div (Result.Cols+1);
    if Slim*100 >= Result.W*80 then
    begin
      Inc(Result.Cols);
      Result.W := Slim;
    end;
    High_ := RowFlowHeightFor(Result.W);
  end;
  Result.H := High_;
  Result.ColGap := Gap;
  if Result.Cols > 1 then
    Result.ColGap := EnsureRange((Avail-Result.Cols*Result.W) div (Result.Cols-1),Gap,S(40));
  // Rows share the height: the cards grow into it before any gap does.
  var Most := MulDiv(Result.H,IfThen(FHost.FSection in [2,3],104,100),100);
  Result.H := EnsureRange((VH-(Rows-1)*Gap) div Rows,Result.H,Most);
  Result.RowGap := Gap;
  if Rows > 1 then
    Result.RowGap := EnsureRange((VH-Rows*Result.H) div (Rows-1),Gap,S(48));
end;

function TIPTVStudioSurface.RowFlowLayout: TRowFlowLayout;
var BaseWidth: Integer; A, B: TRowFlowLayout; P: Double;
begin
  // Each rail endpoint has its own exact layout; the card size, gaps and
  // column count glide between them with the rail animation.
  BaseWidth := GridRect.Width+SideRect.Width;
  A := RowFlowLayoutFor(BaseWidth-S(NavWide));
  B := RowFlowLayoutFor(BaseWidth-S(NavSmall));
  P := EnsureRange((NavWide-FNav.Value)/(NavWide-NavSmall),0.0,1.0);
  Result.W := Max(1,Round(A.W+(B.W-A.W)*P));
  Result.H := Max(1,Round(A.H+(B.H-A.H)*P));
  Result.ColGap := Round(A.ColGap+(B.ColGap-A.ColGap)*P);
  Result.RowGap := Round(A.RowGap+(B.RowGap-A.RowGap)*P);
  Result.Cols := A.Cols;
  Result.Columns := A.Cols+(B.Cols-A.Cols)*P;
end;

function TIPTVStudioSurface.RowFlowRowPitch: Integer;
begin
  var L := RowFlowLayout;
  Result := Max(1,L.H+L.RowGap);
end;

function TIPTVStudioSurface.RowFlowCardWidth: Integer;
begin
  Result := RowFlowLayout.W;
end;

function TIPTVStudioSurface.RowFlowCardHeight: Integer;
begin
  Result := RowFlowLayout.H;
end;

function TIPTVStudioSurface.RowFlowColumns(const View: TRect): Double;
begin
  var L := RowFlowLayout;
  // Rail width rounds to device pixels. Keep the strip within the viewport.
  Result := Min(L.Columns,(View.Width+L.ColGap)/Max(1,L.W+L.ColGap));
end;

function TIPTVStudioSurface.RowOffset: Integer;
begin
  if RowFlowEnabled and (FRowOffsetItem=FFirstItem) then Result := Max(0,FRowOffset)
  else Result := 0;
end;

function TIPTVStudioSurface.RowFlowScrollPos: Integer;
begin
  var Cols := Max(1,VisibleColumns);
  Result := (FFirstItem div Cols)*RowFlowRowPitch+RowOffset;
end;

function TIPTVStudioSurface.RowFlowScrollMax: Integer;
begin
  var Cols := Max(1,VisibleColumns);
  var Rows := (FHost.FFilteredChannels.Count+Cols-1) div Cols;
  var L := RowFlowLayout;
  Result := Max(0,Rows*(L.H+L.RowGap)-L.RowGap-GridRect.Height);
end;

procedure TIPTVStudioSurface.SetRowFlowScrollPos(Value: Integer);
begin
  // Continuous scrolling (owner: dragging jumped a page at a time): whole
  // rows move FFirstItem, the remainder is a pixel offset into that row.
  var Cols := Max(1,VisibleColumns);
  var Pitch := RowFlowRowPitch;
  Value := EnsureRange(Value,0,RowFlowScrollMax);
  FFirstItem := (Value div Pitch)*Cols;
  FRowOffset := Value mod Pitch;
  FRowOffsetItem := FFirstItem;
end;

procedure TIPTVStudioSurface.RowFlowMetrics(const View: TRect;
  out W,H,Gap: Integer; out Strip: Double);
begin
  var L := RowFlowLayout;
  W := L.W;
  H := L.H;
  Gap := L.ColGap;
  Strip := RowFlowColumns(View)*(W+Gap);
end;

function TIPTVStudioSurface.RowFlowFragment(const View: TRect;
  W,H,Gap,Row,Item: Integer; Strip: Double; out Card, Fragment: TRect): Boolean;
var Pitch, Span, Origin, Left, Y: Integer; Clip: TRect;
begin
  Pitch := W+Gap;
  Span := EnsureRange(Round(Strip-Gap),0,Max(0,View.Width));
  Origin := View.Left+(View.Width-Span) div 2;
  Left := Round(Item*Pitch-Row*Strip);
  if PlayerIsArabic then Left := Span-Left-W;
  Y := View.Top+Row*RowFlowRowPitch-RowOffset;
  Card := Rect(Origin+Left,Y,Origin+Left+W,Y+H);
  Clip := Rect(Origin,Max(Y,View.Top),Origin+Span,Min(Y+H,View.Bottom));
  Result := IntersectRect(Fragment,Card,Clip);
end;

function TIPTVStudioSurface.A26Viewport: TRect;
begin
  Result := GridRect;
end;

function TIPTVStudioSurface.A26SectionRect(Index: Integer): TRect;
begin
  Result := NavRect(Index);
end;

function TIPTVStudioSurface.A26FlowColumns: Double;
begin
  if RowFlowEnabled then Result := RowFlowColumns(GridRect)
  else Result := VisibleColumns;
end;

function TIPTVStudioSurface.A26CheckHitMap: Integer;
var View,Card,Part: TRect; W,H,Gap,Row,Item,Index: Integer;
    Strip: Double; Heart: Boolean;
begin
  Result := 0;
  View := GridRect;
  if not RowFlowEnabled or (View.Height<=0) then Exit;
  RowFlowMetrics(View,W,H,Gap,Strip);
  for Row := 0 to (View.Height-1+RowOffset) div RowFlowRowPitch do
    for Item := Max(0,Floor(Row*Strip/(W+Gap))-1) to
      Min(FHost.FFilteredChannels.Count-FFirstItem-1,Ceil(((Row+1)*Strip-Gap)/(W+Gap))) do
      if RowFlowFragment(View,W,H,Gap,Row,Item,Strip,Card,Part) then
      begin
        if not CardAt((Part.Left+Part.Right) div 2,(Part.Top+Part.Bottom) div 2,
          Index,Heart) or (Index<>FFirstItem+Item) then Exit(-1);
        Inc(Result);
      end;
end;

function TIPTVStudioSurface.MorphLayout(State: Integer): TRowFlowLayout;
begin
  Result := RowFlowLayoutFor(GridRect.Width+SideRect.Width-S(IfThen(State=0,NavWide,NavSmall)));
end;

// State: the arrangement FFirstItem belongs to now. The other one starts with
// the row that holds the same first card, so the place in the list is kept.
procedure TIPTVStudioSurface.PrepareMorph(State: Integer);
begin
  if FMorph=nil then FMorph := TObjectDictionary<Integer,TBitmap>.Create([doOwnsValues])
  else FMorph.Clear;
  var Total := FHost.FFilteredChannels.Count;
  if not RowFlowEnabled or (Total=0) or (GridRect.Height<S(60)) then Exit;
  EnsureBuffer;
  FMorphStart[State] := FFirstItem;
  FMorphOffset[State] := RowOffset;
  var Other := 1-State;
  var L := MorphLayout(Other);
  var Pitch := Max(1,L.H+L.RowGap);
  var Rows := (Total+L.Cols-1) div L.Cols;
  var Place := Min((FFirstItem div L.Cols)*Pitch+Min(RowOffset,Pitch-1),
    Max(0,Rows*Pitch-L.RowGap-GridRect.Height));
  FMorphStart[Other] := (Place div Pitch)*L.Cols;
  FMorphOffset[Other] := Place mod Pitch;
  // Every card once in each size; the frames only move and mix these.
  FHoverCard := -1;
  var G := TGPGraphics.Create(FBuffer.Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    for var Kind := 0 to 1 do
    begin
      L := MorphLayout(Kind);
      var Shown := (GridRect.Height+FMorphOffset[Kind]+L.H+L.RowGap-1) div Max(1,L.H+L.RowGap);
      for var Item := FMorphStart[Kind] to Min(Total,FMorphStart[Kind]+Shown*L.Cols)-1 do
      begin
        var Spot := Bounds(GridRect.Left,GridRect.Top,L.W,L.H);
        FBuffer.Canvas.Brush.Style := bsSolid;
        FBuffer.Canvas.Brush.Color := DP_COLOR_SURFACE;
        FBuffer.Canvas.FillRect(Spot);
        DrawCard(G,Item,Spot);
        G.Flush(FlushIntentionSync);
        var Picture := TBitmap.Create;
        Picture.PixelFormat := pf32bit;
        Picture.SetSize(L.W,L.H);
        BitBlt(Picture.Canvas.Handle,0,0,L.W,L.H,FBuffer.Canvas.Handle,Spot.Left,Spot.Top,SRCCOPY);
        FMorph.AddOrSetValue(Item*2+Kind,Picture);
      end;
    end;
  finally G.Free; end;
end;

// The grid moves as one: a place stays a place, all of them glide with the
// edge of the side, and a further column comes in from the far edge. Where
// another card belongs into a place, it is mixed in there.
function TIPTVStudioSurface.DrawMorph(G: TGPGraphics; const View: TRect): Boolean;
var L: array[0..1] of TRowFlowLayout; Edge: array[0..1] of Integer; Pic: array[0..1] of TBitmap;
begin
  Result := False;
  var P := EnsureRange((NavWide-FNav.Value)/(NavWide-NavSmall),0.0,1.0);
  if not FNav.Active or (P<=0) or (P>=1) then
  begin
    if (FMorph<>nil) and not FNav.Active then FMorph.Clear;
    Exit;
  end;
  if (FMorph=nil) or (FMorph.Count=0) then
  begin
    PrepareMorph(Ord(FNavGoal=NavSmall));
    FBuffer.Canvas.Brush.Color := DP_COLOR_SURFACE;
    FBuffer.Canvas.FillRect(View);
  end;
  if FMorph.Count=0 then Exit;
  for var Kind := 0 to 1 do
  begin
    L[Kind] := MorphLayout(Kind);
    var Avail := GridRect.Width+SideRect.Width-S(IfThen(Kind=0,NavWide,NavSmall));
    Edge[Kind] := Max(0,(Avail-(L[Kind].Cols*L[Kind].W+(L[Kind].Cols-1)*L[Kind].ColGap)) div 2);
  end;
  var W := Round(L[0].W+(L[1].W-L[0].W)*P);
  var H := Round(L[0].H+(L[1].H-L[0].H)*P);
  var T := EnsureRange((P-0.1)/0.8,0.0,1.0);
  var Mix: TBlendFunction;
  Mix.BlendOp := AC_SRC_OVER;
  Mix.BlendFlags := 0;
  Mix.AlphaFormat := 0;
  G.Flush(FlushIntentionSync);
  var Row := 0;
  while Row<64 do
  begin
    var Y0: Double := Row*(L[0].H+L[0].RowGap)-FMorphOffset[0];
    var Y1: Double := Row*(L[1].H+L[1].RowGap)-FMorphOffset[1];
    var Y := View.Top+Round(Y0+(Y1-Y0)*P);
    if Y>=View.Bottom then Break;
    for var Col := 0 to Max(L[0].Cols,L[1].Cols)-1 do
    begin
      var X0: Double := Edge[0]+Col*(L[0].W+L[0].ColGap);
      var X1: Double := Edge[1]+Col*(L[1].W+L[1].ColGap);
      var X := Round(X0+(X1-X0)*P);
      if PlayerIsArabic then X := View.Right-X-W else Inc(X,View.Left);
      for var Kind := 0 to 1 do
      begin
        Pic[Kind] := nil;
        if Col<L[Kind].Cols then
          FMorph.TryGetValue((FMorphStart[Kind]+Row*L[Kind].Cols+Col)*2+Kind,Pic[Kind]);
      end;
      var Base := Pic[0];
      if (Base<>nil) and (Pic[1]<>nil) and (Row=0) and (FMorphStart[0]=FMorphStart[1]) then
      begin
        // The same card before and after: one card that only glides.
        DrawCard(G,FMorphStart[0]+Col,Rect(X,Y,X+W,Y+H));
        G.Flush(FlushIntentionSync);
        Continue;
      end;
      // Drawing a card can give the buffer another handle: never keep one.
      if Base<>nil then
      begin
        // Alone in its place it goes away by itself.
        Mix.SourceConstantAlpha := 255;
        if Pic[1]=nil then Mix.SourceConstantAlpha := Round(255*(1-T));
        Winapi.Windows.AlphaBlend(FBuffer.Canvas.Handle,X,Y,W,H,Base.Canvas.Handle,0,0,Base.Width,Base.Height,Mix);
      end;
      if Pic[1]<>nil then
      begin
        Mix.SourceConstantAlpha := Round(255*T);
        Winapi.Windows.AlphaBlend(FBuffer.Canvas.Handle,X,Y,W,H,Pic[1].Canvas.Handle,0,0,Pic[1].Width,Pic[1].Height,Mix);
      end;
    end;
    Inc(Row);
  end;
  Result := True;
end;

procedure TIPTVStudioSurface.DrawRowFlow(G: TGPGraphics; const View: TRect);
var W,H,Gap,Row,Item,First,Last,DCState: Integer;
    Strip: Double; Card,Fragment: TRect; State: GraphicsState;
begin
  if (View.Width<=0) or (View.Height<=0) then Exit;
  if DrawMorph(G,View) then Exit;
  RowFlowMetrics(View,W,H,Gap,Strip);
  for Row := 0 to (View.Height-1+RowOffset) div RowFlowRowPitch do
  begin
    First := Max(0,Floor(Row*Strip/(W+Gap))-1);
    Last := Min(FHost.FFilteredChannels.Count-FFirstItem-1,
      Ceil(((Row+1)*Strip-Gap)/(W+Gap)));
    for Item := First to Last do
    begin
      if not RowFlowFragment(View,W,H,Gap,Row,Item,Strip,Card,Fragment) then Continue;
      if Fragment=Card then
        DrawCard(G,FFirstItem+Item,Card)
      else
      begin
        DCState := SaveDC(FBuffer.Canvas.Handle);
        State := G.Save;
        FRowTextClip := Fragment;
        try
          IntersectClipRect(FBuffer.Canvas.Handle,Fragment.Left,Fragment.Top,
            Fragment.Right,Fragment.Bottom);
          G.SetClip(MakeRect(Fragment.Left,Fragment.Top,Fragment.Width,
            Fragment.Height),CombineModeIntersect);
          DrawCard(G,FFirstItem+Item,Card);
        finally
          FRowTextClip := TRect.Empty;
          G.Restore(State);
          RestoreDC(FBuffer.Canvas.Handle,DCState);
        end;
      end;
    end;
  end;
end;

function TIPTVStudioSurface.VisibleColumns: Integer;
begin
  // Exactly one card topology exists at all times. There is no midpoint swap,
  // old/new image layering or dimming overlay to cause a visible flash.
  if RowFlowEnabled then Exit(Max(1,Floor(RowFlowColumns(GridRect)+0.000001)));
  // Home always fits fixed 192 px cards to the current width.
  if TilesShown then
    Exit(EnsureRange(Round((GridRect.Width+S(14))/(S(286)+S(14))),1,12));
  Result := Max(1,FColumns);
end;

function TIPTVStudioSurface.ReflowProgress: Double;
begin
  // Use the same monotonic clock/tween as the sidebar; Paint never changes
  // animation state or reads a second independent clock.
  if not FReflow.Active then Exit(1.0);
  // UiTween's cubic ease-out has a fast initial impulse. Recover its
  // linear clock phase and apply a symmetric smoothstep just for cards.
  // Nav and accordion keep their already approved timing.
  var LinearT := 1.0-Power(1.0-EnsureRange(FReflow.Value,0.0,1.0),1.0/3.0);
  Result := LinearT*LinearT*(3.0-2.0*LinearT);
end;

function TIPTVStudioSurface.MaxFirstItem: Integer;
var
  Cols, Rows: Integer;
begin
  Cols := VisibleColumns;
  if RowFlowEnabled then
    Rows := Max(1,(GridRect.Height+RowFlowLayout.RowGap) div RowFlowRowPitch)
  else
    Rows := Max(1,GridRect.Height div Max(1,CardRect(0,Cols).Height+S(12)));
  if not FHost.FLibraryGrid.Visible and (FHost.FSection<>0) then
    Result := Max(0,FHost.FFilteredChannels.Count-Max(1,GridRect.Height div S(43)))
  else
    Result := Max(0,FHost.FFilteredChannels.Count-Rows*Cols);
end;

function TIPTVStudioSurface.ViewToggleRect: TRect;
begin
  var M := MainRect;
  Result := Side(M,M.Width-S(76),HeaderTop-M.Top+S(52),S(76),S(34));
end;

function TIPTVStudioSurface.ProfileRect: TRect;
begin
  var Rail := RailRect;
  Result := Rect(Rail.Left+S(8),Rail.Bottom-S(66),Rail.Right-S(8),Rail.Bottom-S(8));
end;

function TIPTVStudioSurface.SectionArrowRect(Index: Integer): TRect;
begin
  Result := TRect.Empty; // the groups have a place of their own
end;

function TIPTVStudioSurface.FilterRect(Index: Integer): TRect;
begin
  var M := MainRect;
  var Near := 0;
  if HasGroups then Near := ToggleRect.Width+S(8);
  var Wide := 0;
  for var I := 0 to Index do
  begin
    if I>0 then Inc(Near,Wide+S(8));
    Wide := S(40)+WordWidth(FilterValue(I));
    if RoomyTools then Inc(Wide,WordWidth(FilterName(I))+S(6));
  end;
  Result := Side(M,Near,HeaderTop-M.Top+S(52),Wide,S(34));
end;

function TIPTVStudioSurface.CategoryRows: TRect;
begin
  var C := CategoryRect;
  Result := Rect(C.Left+S(2),C.Top+S(56),C.Right-S(8),C.Bottom-S(8));
  if PlayerIsArabic then Result := Rect(C.Left+S(8),Result.Top,C.Right-S(2),Result.Bottom);
  if (Result.Height<S(26)) or (FNav.Value<=NavSmall+1) then Result := TRect.Empty;
end;

function TIPTVStudioSurface.CategoryLimit: Integer;
begin
  Result := Max(0,FHost.FVisibleCategories.Items.Count-
    Max(1,CategoryRows.Height div S(GroupPitch)));
end;

function TIPTVStudioSurface.ScrollTrackRect(Category: Boolean): TRect;
var R: TRect; X: Integer;
begin
  if Category then
  begin
    R := CategoryRows;
    X := R.Right-S(7);
    if PlayerIsArabic then X := R.Left+S(2);
  end
  else
  begin
    R := GridRect;
    // The thumb sits in the gutter, outside the content clipping rectangle.
    X := R.Right+S(5);
    if PlayerIsArabic then X := R.Left-S(12);
  end;
  Result := Rect(X,R.Top+S(3),X+S(7),R.Bottom-S(5));
end;

function TIPTVStudioSurface.ScrollThumbRect(Category: Boolean): TRect;
var Track: TRect; Limit,Offset,Height,Y: Integer;
begin
  Track := ScrollTrackRect(Category);
  if Category then
  begin
    if CategoryRows.IsEmpty then Exit(TRect.Empty);
    Limit := CategoryLimit;
    Offset := FCategoryScroll;
  end
  else if RowFlowEnabled then
  begin
    Limit := RowFlowScrollMax;
    Offset := RowFlowScrollPos;
  end
  else
  begin
    Limit := MaxFirstItem;
    Offset := FFirstItem;
  end;
  if (Limit<=0) or (Track.Height<=0) then Exit(TRect.Empty);
  Height := Min(Track.Height,S(33));
  Y := Track.Top+MulDiv(EnsureRange(Offset,0,Limit),Track.Height-Height,Limit);
  Result := Rect(Track.Left,Y,Track.Right,Y+Height);
end;

procedure TIPTVStudioSurface.DrawScroll(G: TGPGraphics; Category: Boolean);
var Track,Thumb: TRect; Ink: TColor; X: Single;
begin
  Thumb := ScrollThumbRect(Category);
  if Thumb.IsEmpty then Exit;
  Track := ScrollTrackRect(Category);
  X := (Track.Left+Track.Right)/2;
  FPen.SetLineCap(LineCapRound,LineCapRound,DashCapRound);
  FPen.SetColor(MakeGDIColor(DP_COLOR_BORDER));
  FPen.SetWidth(S(2));
  G.DrawLine(FPen,X,Single(Track.Top+S(1)),X,Single(Track.Bottom-S(1)));
  Ink := DP_COLOR_SCROLL;
  if (Category and (FDragThumb=2)) or (not Category and (FDragThumb=1)) then Ink := DP_COLOR_TEXT;
  RoundRect(G,Thumb,S(5),Ink);
end;

// Everything on a card keeps its share of it when the viewer chooses how many
// stand in a row; left to itself the card has its usual size.
function TIPTVStudioSurface.CardScale(W: Integer): Double;
begin
  Result := 1;
  if (FHost.FCardsInRow>0) and (FHost.FSection in [1,2,3]) then Result := EnsureRange(W/S(192),0.86,1.55);
end;

function TIPTVStudioSurface.CS(Value, W: Integer): Integer;
begin
  Result := Round(S(Value)*CardScale(W));
end;

function TIPTVStudioSurface.CardPt(Value, W: Integer): Integer;
begin
  Result := Max(8,Round(Value*CardScale(W)));
end;

// Home and the favourites hold films, series and channels side by side: each
// keeps the shape of its own picture, with its words beside it.
function TIPTVStudioSurface.TilesShown: Boolean;
begin
  Result := (FHost.FSection in [0,4]) and Assigned(FHost.FLibraryGrid) and
    (FHost.FLibraryGrid.Visible or (FHost.FSection=0));
end;

function TIPTVStudioSurface.TilePicture(const Card: TRect; Poster: Boolean): TRect;
begin
  var High_ := Card.Height-S(16);
  Result := Side(Card,S(8),S(8),IfThen(Poster,High_*2 div 3,Min(High_*13 div 10,Card.Width*42 div 100)),High_);
end;

procedure TIPTVStudioSurface.DrawTileWords(G: TGPGraphics; Target: TCanvas; Channel: TIPTVChannel; const Card, Art: TRect);
begin
  var From := Art.Width+S(8+13);
  var Wide := Card.Width-From-S(12);
  if Wide<S(30) then Exit;
  var Meta := '';
  var Done: Double := 0;
  if Channel.Indexed and (Channel.LibraryEntry.DurationMS>0) then
    Done := EnsureRange(Channel.LibraryEntry.PositionMS/Channel.LibraryEntry.DurationMS,0.0,1.0);
  var Kind := ClassifyMediaKind(Channel);
  if SameText(Kind,'Live TV') then Meta := Channel.Group
  else
  begin
    Meta := Translate(IfThen(SameText(Kind,'Series') or SameText(Kind,'Episode'),'Series','Movie'));
    if Channel.Rating>0 then Meta := Meta+'  ·  '+FormatFloat('0.0',Channel.Rating,TFormatSettings.Invariant);
  end;
  // Up to two lines of the name, with what it is right below.
  Target.Font.Name := PlayerUIFont;
  Target.Font.Size := 10;
  Target.Font.Style := [fsBold];
  Target.Font.Color := DP_COLOR_TEXT;
  Target.Font.Quality := fqClearType;
  SetBkMode(Target.Handle,TRANSPARENT);
  var Flags: Cardinal := DT_WORDBREAK or DT_NOPREFIX or DT_END_ELLIPSIS or DT_EDITCONTROL;
  if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
  var Line := Target.TextHeight('Ag');
  var Box := Rect(0,0,Wide,Line*2);
  DrawTextW(Target.Handle,PWideChar(Channel.Name),Length(Channel.Name),Box,Flags or DT_CALCRECT);
  var Tall := EnsureRange(Box.Height,Line,Line*2);
  var Total := Tall+S(3)+S(18)+IfThen(Done>0,S(11),0);
  var Top := (Card.Height-Total) div 2;
  Box := Side(Card,From,Top,Wide,Tall);
  DrawTextW(Target.Handle,PWideChar(Channel.Name),Length(Channel.Name),Box,Flags);
  TextAtCanvas(Target,Meta,Side(Card,From,Top+Tall+S(3),Wide,S(18)),9,DP_COLOR_MUTED,False,False);
  if Done<=0 then Exit;
  RoundRect(G,Side(Card,From,Top+Total-S(4),Wide,S(4)),S(2),DP_COLOR_TEXT,clNone,40);
  RoundRect(G,Side(Card,From,Top+Total-S(4),Max(S(4),Round(Wide*Done)),S(4)),S(2),DP_COLOR_ACCENT,clNone);
end;

function TIPTVStudioSurface.CardActionRect(const Card: TRect; Heart: Boolean): TRect;
var Art: TRect;
begin
  if TilesShown and Heart then Exit(Side(Card,Card.Width-S(35),S(6),S(29),S(27)));
  var K := Card.Width;
  Art := Rect(Card.Left+S(5),Card.Top+S(5),Card.Right-S(5),Card.Bottom-S(50));
  if Heart then Result := Rect(Art.Right-S(5)-CS(29,K),Art.Top+S(6),Art.Right-S(5),Art.Top+S(6)+CS(27,K))
  else Result := Rect(Art.Left+S(8),Art.Top+S(7),Art.Left+S(8)+CS(55,K),Art.Top+S(7)+CS(21,K));
end;

function TIPTVStudioSurface.CardRect(Index, Cols: Integer): TRect;
var
  View: TRect;
  Gap, ColGap, W, H, X, Y, Row, Col, FirstRow, Leftover, StartX: Integer;
  Available, GroupWidth: Integer;
begin
  View := GridRect;
  Cols := Max(1,Cols);
  Gap := S(14);
  ColGap := Gap;
  Available := Max(1,View.Width);
  W := Max(1,(Available-(Cols-1)*Gap) div Cols);
  // A08 could stretch three posters to 300+ px on sidebar collapse, only to
  // shrink them at the next column commit. Bound transitional card size; any
  // temporary spare space is centered rather than deforming a poster.
  if TilesShown then W := Max(1,W)
  else if FA19Enabled then W := Min(W,S(206))
  else W := Min(W,S(226));
  GroupWidth := Cols*W+(Cols-1)*Gap;
  StartX := View.Left+Max(0,(Available-GroupWidth) div 2);
  Leftover := 0;
  if TilesShown then
  begin
    // Home: fixed card size and spacing from the content edge, so the whole
    // row moves together when the sidebar opens or closes (owner report: a
    // stretched gap left one card in place while the next one moved).
    StartX := View.Left;
    if PlayerIsArabic then StartX := View.Right-(Cols*W+(Cols-1)*Gap);
    Leftover := 0;
  end;
  // Fully use the viewport when the chosen topology already fits naturally.
  if GroupWidth+Cols > Available then
  begin
    Leftover := Max(0,Available-GroupWidth);
    StartX := View.Left;
  end;
  // Keep the FIRST VISIBLE ITEM anchored when the column count changes.
  // Rounding FFirstItem to a new column multiple teleports the row content.
  FirstRow := Max(0,Index-FFirstItem);
  Row := FirstRow div Cols;
  Col := FirstRow mod Cols;
  if PlayerIsArabic then Col := Cols-1-Col;
  X := StartX+Col*(W+ColGap)+Min(Col,Leftover);
  Inc(W,Ord(Col<Leftover));
  if TilesShown then H := Min(S(112),Max(1,View.Height))
  else if FHost.FSection in [2,3] then
  begin
    // Match the artwork area to a 2:3 poster while reserving a caption.
    H := Min(S(38)+MulDiv(W,3,2),Max(S(100),View.Height-S(9)));
  end
  else
  begin
    H := MulDiv(W-S(12),9,16)+S(42);
  end;
  Y := View.Top+Row*(H+Gap);
  Result := Rect(X,Y,X+W,Y+H);
end;

function TIPTVStudioSurface.AnimatedCardRect(Index: Integer): TRect;
var
  OldSlot, NewSlot, View: TRect;
  P: Double;
  OldVisible, NewVisible: Boolean;
  function Between(A, B: Integer): Integer;
  begin
    Result := Round(A + (B - A) * P);
  end;
begin
  NewSlot := CardRect(Index,VisibleColumns);
  if FA19Enabled then
  begin
    if FA19Motion.Active and FA19Motion.HasSafeRects and
       (Index >= FA19Motion.FirstItem) and
       (Index < FA19Motion.FirstItem+FA19Motion.ItemCount) then
      Exit(FA19Motion.CurrentRect(Index-FA19Motion.FirstItem));
    Exit(NewSlot); // no A18 diagonal FLIP in the new safe engine
  end;
  // Only ONE card instance is rendered. Both layouts are mathematical
  // positions, NOT captured images, overlapped card controls or a wipe.
  if not FReflow.Active or (FReflowFromColumns=FColumns) then
    Exit(NewSlot);
  OldSlot := CardRect(Index,FReflowFromColumns);
  View := GridRect;
  // Freeze visibility classification when FLIP starts. Re-evaluating it
  // from a resizing View every frame can make an item teleport mid-tween.
  OldVisible := ((Index-FFirstItem) div Max(1,FReflowFromColumns))<FReflowOldRows;
  NewVisible := ((Index-FFirstItem) div Max(1,FColumns))<FReflowNewRows;
  // A newly wrapped card is often BELOW the visible row in the old grid.
  // Do not drag it diagonally over other posters. Slide it in from the
  // outer viewport edge on its FINAL row; reverse the move for exits.
  // Both arrangements remain single-owner, single-draw and clip to View.
  if not OldVisible and NewVisible then
  begin
    if PlayerIsArabic then
      OffsetRect(OldSlot,View.Left-S(12)-OldSlot.Right,
        NewSlot.Top-OldSlot.Top)
    else
      OffsetRect(OldSlot,View.Right+S(12)-OldSlot.Left,
        NewSlot.Top-OldSlot.Top);
  end
  else if OldVisible and not NewVisible then
  begin
    if PlayerIsArabic then
      OffsetRect(NewSlot,View.Left-S(12)-NewSlot.Right,
        OldSlot.Top-NewSlot.Top)
    else
      OffsetRect(NewSlot,View.Right+S(12)-NewSlot.Left,
        OldSlot.Top-NewSlot.Top);
  end;
  P := ReflowProgress;
  Result := Rect(Between(OldSlot.Left,NewSlot.Left),
    Between(OldSlot.Top,NewSlot.Top),
    Between(OldSlot.Right,NewSlot.Right),
    Between(OldSlot.Bottom,NewSlot.Bottom));
end;

function TIPTVStudioSurface.A19Identity(Index: Integer): string;
var
  Channel: TIPTVChannel;
begin
  Result := '';
  if (Index < 0) or (Index >= FHost.FFilteredChannels.Count) then Exit;
  Channel := FHost.FFilteredChannels[Index];
  if Channel = nil then Exit;
  // Empty Provider IDs are permitted: use stable object identity within
  // this catalog generation, not the duplicate media Name or row label.
  Result := Channel.ProviderID;
  if Result = '' then Result := Channel.HistoryKey;
  // ProviderID alone is not globally unique across malformed playlists.
  // Preserve it for QA while disambiguating with the actual stable item.
  Result := Result + '/object/' + IntToHex(NativeUInt(Pointer(Channel)),8);
end;

function TIPTVStudioSurface.A21RouteProgress: Double;
var Phase: Double;
begin
  if not FA19Motion.UniformTiming then Exit(FReflow.Value);
  // UiTween still owns time. Invert its cubic ease-out to recover the
  // uniform segment clock; do NOT accelerate the entire multi-wave route
  // at the start and then crawl through its final waves.
  Phase := 1.0-Power(1.0-EnsureRange(FReflow.Value,0.0,1.0),1.0/3.0);
  Result := FA21Start+(FA21Target-FA21Start)*Phase;
end;

procedure TIPTVStudioSurface.A21Retarget(const Target: Double; Tick: UInt64; Duration: Integer);
var Current: Double;
begin
  FReflow.Advance(Tick);
  Current := A21RouteProgress;
  FA21Start := Current;
  FA21Target := Target;
  FReflow.Reset(0);
  if Abs(Target-Current) < 0.000001 then FReflow.Reset(1)
  else FReflow.MoveTo(1,Tick,Max(70,Round(Duration*Abs(Target-Current))));
end;

function TIPTVStudioSurface.A19UpdateVisualRects: Boolean;
var
  I: Integer;
  Finals, OldFinals: TA19RectArray;
  Identities: array[0..A19_MAX_CARDS-1] of string;
begin
  Result := False;
  if not FA19Enabled or not FA19Motion.Active then Exit;
  for I := 0 to FA19Motion.ItemCount-1 do
  begin
    Identities[I] := A19Identity(FA19Motion.FirstItem+I);
    OldFinals[I] := CardRect(FA19Motion.FirstItem+I,FA19Motion.OldColumns);
    Finals[I] := CardRect(FA19Motion.FirstItem+I,FA19Motion.NewColumns);
  end;
  if not FA19Motion.Matches(Identities,FFirstItem,FA19Motion.ItemCount) then
  begin
    // Filters/catalog changed while animating; never associate an old
    // visual rectangle with a different Provider ID.
    FA19Motion.Cancel;
    FReflow.Reset(1);
    Exit;
  end;
  Result := FA19Motion.Update(A21RouteProgress,GridRect,CurrentPPI,
    FHost.FSection,PlayerIsArabic,OldFinals,Finals);
end;

procedure TIPTVStudioSurface.EnsureBuffer;
var
  W, H: Integer;
begin
  W := Max(1, ClientWidth);
  H := Max(1, ClientHeight);
  if (FBuffer.Width >= W) and (FBuffer.Height >= H) then Exit;
  FBufferWhole := False;
  FBuffer.SetSize(((W+127) div 128)*128, ((H+127) div 128)*128);
end;

// The shape lies on whole pixels: full sides, and corners smoothed once.
// Inset keeps a layer underneath out of the edge of the one above it; two
// layers with one edge would harden it to steps.
procedure TIPTVStudioSurface.ShapePath(const R: TRect; Rad: Integer; Inset: Single);
begin
  var X: Single := R.Left-0.5+Inset; var Y: Single := R.Top-0.5+Inset;
  var W: Single := Max(1,R.Width-2*Inset); var H: Single := Max(1,R.Height-2*Inset);
  var D: Single := Min(2*(Rad-Inset),Min(W,H));
  FPath.Reset;
  if D>1 then
  begin
    FPath.AddArc(X,Y,D,D,180,90);
    FPath.AddArc(X+W-D,Y,D,D,270,90);
    FPath.AddArc(X+W-D,Y+H-D,D,D,0,90);
    FPath.AddArc(X,Y+H-D,D,D,90,90);
    FPath.CloseFigure;
  end
  else FPath.AddRectangle(MakeRect(X,Y,W,H));
end;

procedure TIPTVStudioSurface.RoundRect(G: TGPGraphics;
  const R: TRect; Rad: Integer; FillColor: TColor; EdgeColor: TColor; FillAlpha: Byte);
begin
  if (R.Width <= 0) or (R.Height <= 0) then Exit;
  var Rim := EdgeColor <> clNone;
  ShapePath(R,Rad,0.5*Ord(Rim));
  FBrush.SetColor(MakeGDIColor(FillColor,FillAlpha));
  G.FillPath(FBrush,FPath);
  if not Rim then Exit;
  FPen.SetColor(MakeGDIColor(EdgeColor));
  FPen.SetWidth(1);
  G.DrawPath(FPen,FPath);
end;

procedure TIPTVStudioSurface.TextAt(const Value: string; const R: TRect;
  PtSize: Integer; Ink: TColor; Bold, Center: Boolean);
begin
  TextAtCanvas(FBuffer.Canvas, Value, R, PtSize, Ink, Bold, Center);
end;

procedure TIPTVStudioSurface.TextAtCanvas(Target: TCanvas; const Value: string; const R: TRect;
  PtSize: Integer; Ink: TColor; Bold, Center: Boolean);
var
  T: TRect;
  Flags: Cardinal;
  DC: HDC;
  Saved: Integer;
begin
  if R.IsEmpty or (Value='') then Exit;
  Target.Font.Name := PlayerUIFont;
  Target.Font.Size := PtSize;
  Target.Font.Color := Ink;
  Target.Font.Quality := fqClearType;
  if Bold then Target.Font.Style := [fsBold]
  else Target.Font.Style := [];
  SetBkMode(Target.Handle,TRANSPARENT);
  T := R;
  Flags := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
  if Center then Flags := Flags or DT_CENTER
  else if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
  // GDI+ operations can reset the underlying HDC clip. Apply the fragment
  // again after all canvas/font setup, on the exact HDC passed to DrawText.
  DC := Target.Handle;
  if FRowTextClip.IsEmpty then
    DrawTextW(DC,PWideChar(Value),Length(Value),T,Flags)
  else
  begin
    Saved := SaveDC(DC);
    if Saved=0 then Exit;
    try
      IntersectClipRect(DC,FRowTextClip.Left,FRowTextClip.Top,
        FRowTextClip.Right,FRowTextClip.Bottom);
      DrawTextW(DC,PWideChar(Value),Length(Value),T,Flags);
    finally
      RestoreDC(DC,Saved);
    end;
  end;
end;

procedure TIPTVStudioSurface.DrawSidebar(G: TGPGraphics; RailOnly: Boolean);
var
  Nav,Rail,R: TRect;
begin
  Nav := SideRect;
  Rail := RailRect;
  RoundRect(G,Nav,S(14),DP_COLOR_BG);
  // A series opened from a page still belongs to that page.
  var Lit := FPageTool;
  if (Lit<0) and (FSeriesPane<>nil) and FSeriesPane.Visible then Lit := FBackTool;
  // The chosen section, with the small bar at its side.
  R := NavRect(0);
  R.Offset(0,S(Round(FPill.Value*0.64)));
  var Half := S(12)+Min(S(9),Round(Abs(FPill.Value-FPillGoal)/100*S(6)));
  if Lit>=0 then begin if Lit=AccountPage then R := ProfileRect else R := ToolRect(Lit); Half := S(12); end;
  if not R.IsEmpty then RoundRect(G,R,S(11),SelectedFill(Ord((Lit<0) and (FHoverNav=FHost.FSection))));
  if not R.IsEmpty then RoundRect(G,Side(R,0,R.Height div 2-Half,S(3),2*Half),S(2),DP_COLOR_ACCENT);
  for var I := 0 to 4 do
  begin
    R := NavRect(I);
    var Chosen := (I=FHost.FSection) and (Lit<0);
    if not Chosen and (I=FHoverNav) then RoundRect(G,R,S(11),MixColor(DP_COLOR_BG,DP_COLOR_TEXT,0.07));
    var Ink := MixColor(DP_COLOR_MUTED,DP_COLOR_TEXT,0.3*Ord(I=FHoverNav));
    DrawUiGlyph(G,SectionGlyphs[I],R.CenterPoint.X,R.Top+S(22),S(22),
      MakeGDIColor(IfThen(Chosen,DP_COLOR_ACCENT,Ink)));
    TextAt(Translate(RailNames[I]),Rect(R.Left-S(6),R.Top+S(36),R.Right+S(6),R.Top+S(54)),8,
      IfThen(Chosen or (I=FHoverNav),DP_COLOR_TEXT,DP_COLOR_MUTED),False,True);
  end;
  if not ToolRect(0).IsEmpty then
  begin
    var Line := Rect(R.Left+S(12),R.Bottom+S(8),R.Right-S(12),R.Bottom+S(9));
    RoundRect(G,Line,1,MixColor(DP_COLOR_BG,DP_COLOR_TEXT,0.12));
  end;
  for var I := 0 to High(RailTools) do
  begin
    R := ToolRect(I);
    if R.IsEmpty then Break;
    var Picked := I=Lit;
    if (I=FHoverTool) and not Picked then RoundRect(G,R,S(11),MixColor(DP_COLOR_BG,DP_COLOR_TEXT,0.07));
    if Picked then DrawUiGlyph(G,RailTools[I].Glyph,R.CenterPoint.X,R.Top+S(22),S(22),MakeGDIColor(DP_COLOR_ACCENT))
    else DrawUiGlyph(G,RailTools[I].Glyph,R.CenterPoint.X,R.Top+S(22),S(22),
      MakeGDIColor(MixColor(DP_COLOR_MUTED,DP_COLOR_TEXT,0.3*Ord(I=FHoverTool))));
    TextAt(Translate(RailTools[I].Name),Rect(R.Left-S(6),R.Top+S(36),R.Right+S(6),R.Top+S(54)),8,
      IfThen(Picked or (I=FHoverTool),DP_COLOR_TEXT,DP_COLOR_MUTED),False,True);
  end;
  // The account at the foot of the rail.
  R := ProfileRect;
  if FHoverProfile and (Lit<>AccountPage) then RoundRect(G,R,S(11),MixColor(DP_COLOR_BG,DP_COLOR_TEXT,0.07));
  var Avatar := Bounds(R.CenterPoint.X-S(15),R.Top+S(5),S(30),S(30));
  if Assigned(FHost.FProfileImage) then
  begin
    var ImageState := G.Save;
    try
      FClipPath.Reset;
      FClipPath.AddEllipse(Avatar.Left,Avatar.Top,Avatar.Width,Avatar.Height);
      G.SetClip(FClipPath,CombineModeIntersect);
      var Scale := Max(Avatar.Width/FHost.FProfileImage.GetWidth,Avatar.Height/FHost.FProfileImage.GetHeight);
      var W := FHost.FProfileImage.GetWidth*Scale;
      var H := FHost.FProfileImage.GetHeight*Scale;
      G.DrawImage(FHost.FProfileImage,Avatar.CenterPoint.X-W/2,Avatar.CenterPoint.Y-H/2,W,H);
    finally
      G.Restore(ImageState);
    end;
  end
  else
  begin
    RoundRect(G,Avatar,S(15),DP_COLOR_ELEVATED);
    DrawUiGlyph(G,ugPerson,Avatar.CenterPoint.X,Avatar.CenterPoint.Y,S(18),MakeGDIColor(DP_COLOR_ACCENT));
  end;
  TextAt(Translate('Account'),Rect(R.Left-S(6),R.Top+S(37),R.Right+S(6),R.Top+S(55)),8,
    IfThen(FHoverProfile or (Lit=AccountPage),DP_COLOR_TEXT,DP_COLOR_MUTED),False,True);
  if RailOnly or (Nav.Width<=Rail.Width+S(8)) then Exit; // nothing of the groups to see yet

  // The groups of the section.
  var Clip := FBuffer.Canvas.Handle;
  var Saved := SaveDC(Clip);
  var State := G.Save;
  try
    var Shown := Rect(Rail.Right,Nav.Top,Nav.Right-S(4),Nav.Bottom);
    if PlayerIsArabic then Shown := Rect(Nav.Left+S(4),Nav.Top,Rail.Left,Nav.Bottom);
    IntersectClipRect(Clip,Shown.Left,Shown.Top,Shown.Right,Shown.Bottom);
    FRowTextClip := Shown;
    G.SetClip(MakeRect(Shown.Left,Shown.Top,Shown.Width,Shown.Height),CombineModeIntersect);
    var Cat := CategoryRect;
    RoundRect(G,Side(Cat,0,S(16),1,Cat.Height-S(32)),0,DP_COLOR_BORDER);
    var Box := Side(Cat,S(12),S(10),Cat.Width-S(22),S(36));
    RoundRect(G,Box,S(8),DP_COLOR_ELEVATED,DP_COLOR_BORDER);
    var Glass := Side(Box,S(8),0,S(20),Box.Height);
    DrawUiGlyph(G,ugSearch,Glass.CenterPoint.X,Glass.CenterPoint.Y,S(16),MakeGDIColor(DP_COLOR_MUTED));
    if not FCategoryEdit.Visible then
    begin
      var Words := FCategoryEdit.Text;
      if Words='' then Words := Translate('Search categories');
      TextAt(Words,Side(Box,S(34),0,Box.Width-S(42),Box.Height),9,DP_COLOR_MUTED);
    end;
    var Rows := CategoryRows;
    var First := EnsureRange(FCategoryScroll,0,CategoryLimit);
    for var I := First to FHost.FVisibleCategories.Items.Count-1 do
    begin
      var Y := (I-First)*S(GroupPitch);
      if Rows.IsEmpty or (Y+S(GroupPitch-2)>Rows.Height) then Break;
      R := Side(Rows,S(10),Y,Rows.Width-S(10)-S(10)*Ord(CategoryLimit>0),S(GroupPitch-2));
      var Chosen := (I=FHost.FVisibleCategories.ItemIndex) or
        ((I=0) and (FHost.FVisibleCategories.ItemIndex<0) and (FCategoryEdit.Text='')); // the first one is everything
      if Chosen then RoundRect(G,R,S(8),SelectedFill(Ord(I=FHoverCategory)))
      else if I=FHoverCategory then RoundRect(G,R,S(8),MixColor(DP_COLOR_BG,DP_COLOR_TEXT,0.07));
      if Chosen then RoundRect(G,Side(R,0,R.Height div 2-S(8),S(3),S(16)),S(2),DP_COLOR_ACCENT);
      var Value := FHost.FVisibleCategories.Items[I];
      var Room := R.Width-S(20);
      var Paren := LastDelimiter('(',Value);
      if (Paren>1) and Value.EndsWith(')') then
      begin
        var Number := Copy(Value,Paren+1,Length(Value)-Paren-1);
        if IsCatalogCountSuffix(Number) then
        begin
          Value := TrimRight(Copy(Value,1,Paren-1));
          FBuffer.Canvas.Font.Name := PlayerUIFont;
          FBuffer.Canvas.Font.Size := 8;
          FBuffer.Canvas.Font.Style := [];
          var Wide := FBuffer.Canvas.TextWidth(Number)+S(4);
          TextAt(Number,Side(R,R.Width-S(8)-Wide,0,Wide,R.Height),8,DP_COLOR_MUTED,False,True);
          Dec(Room,Wide+S(6));
        end;
      end;
      TextAt(Value,Side(R,S(12),0,Room,R.Height),9,
        IfThen(Chosen or (I=FHoverCategory),DP_COLOR_TEXT,MixColor(DP_COLOR_MUTED,DP_COLOR_TEXT,0.6)));
    end;
    DrawScroll(G,True);
  finally
    FRowTextClip := TRect.Empty;
    G.Restore(State);
    RestoreDC(Clip,Saved);
  end;
end;

procedure TIPTVStudioSurface.DrawDetails(G: TGPGraphics);
begin
  // What is chosen now, with everything that can be done with it.
  var R := DetailsRect;
  if R.IsEmpty then Exit;
  RoundRect(G,R,S(13),DP_COLOR_ELEVATED,DP_COLOR_BORDER);
  var Tile := Side(R,S(12),S(11),S(78),R.Height-S(22));
  RoundRect(G,Tile,S(9),DP_COLOR_BG);
  var Logo: TGPImage := nil;
  var Shown: TIPTVChannel := nil;
  if InRange(FHost.lstChannels.ItemIndex,0,FHost.FFilteredChannels.Count-1) then
    Shown := FHost.FFilteredChannels[FHost.lstChannels.ItemIndex];
  if (Shown<>nil) and (Shown.LogoUrl<>'') and Assigned(FHost.FLogoCache) then
    FHost.FLogoCache.TryGetValue(Shown.LogoUrl,Logo);
  if Assigned(Logo) and (Logo.GetWidth>0) and (Logo.GetHeight>0) then
    DrawPicture(G,Shown.LogoUrl,Logo,Tile,S(9),False)
  else DrawUiGlyph(G,SectionGlyphs[EnsureRange(FHost.FSection,1,3)],Tile.CenterPoint.X,Tile.CenterPoint.Y,S(24),
    MakeGDIColor(DP_COLOR_MUTED));
  var Words := Side(R,S(104),0,Max(1,R.Width-S(104+14)-FActionsWidth),R.Height);
  // Say nothing twice, and no name without its value.
  var Facts := Trim(FHost.lblInfoEPG.Caption);
  if Facts.EndsWith(':') and (Facts.LastIndexOf('|')>0) then
    Facts := Trim(Facts.Substring(0,Facts.LastIndexOf('|')));
  if (Shown<>nil) and (Shown.TvgId<>'') and Facts.EndsWith(Shown.TvgId) and (Facts.LastIndexOf('|')>0) then
    Facts := Trim(Facts.Substring(0,Facts.LastIndexOf('|')));
  var More := Trim(FHost.lblInfoUrl.Caption);
  if (More<>'') and Facts.EndsWith(More) then More := '';
  var Lines := 2 + Ord(More<>'');
  var Top := R.CenterPoint.Y-S(IfThen(Lines=3,31,22));
  TextAt(FHost.lblInfoName.Caption,Rect(Words.Left,Top,Words.Right,Top+S(24)),11,DP_COLOR_TEXT,True);
  TextAt(Facts,Rect(Words.Left,Top+S(24),Words.Right,Top+S(43)),8,DP_COLOR_MUTED);
  TextAt(More,Rect(Words.Left,Top+S(43),Words.Right,Top+S(62)),8,DP_COLOR_MUTED);
end;

procedure TIPTVStudioSurface.ClearCardRasters;
begin
  if FCardRasters <> nil then FCardRasters.Clear;
  if FCardRasterSeen <> nil then FCardRasterSeen.Clear;
  FCardRasterBytes := 0;
end;

function TIPTVStudioSurface.ReserveCardRaster(Bytes: Int64): Boolean;
const EntryLimit = 64;
var Candidate, Oldest: string; OldestUse: UInt64; Entry: TA23CardRaster;
begin
  Result := False;
  var Budget:=IPTVCardRasterBudget;
  if (FCardRasters = nil) or (Bytes <= 0) or (Bytes > Budget) then Exit;
  while (FCardRasters.Count >= EntryLimit) or
        (FCardRasterBytes + Bytes > Budget) do
  begin
    Oldest := '';
    OldestUse := High(UInt64);
    for Candidate in FCardRasters.Keys do
    begin
      Entry := FCardRasters[Candidate];
      if Entry.LastUse < OldestUse then
      begin
        OldestUse := Entry.LastUse;
        Oldest := Candidate;
      end;
    end;
    if Oldest = '' then Exit;
    Dec(FCardRasterBytes,FCardRasters[Oldest].Bytes);
    FCardRasters.Remove(Oldest);
    Inc(FCardRasterEvictions);
  end;
  Result := True;
end;

function TIPTVStudioSurface.TryBlitCardRaster(G: TGPGraphics;
  Entry: TA23CardRaster; const R: TRect): Boolean;
var DC: HDC; Clip, Visible, View, Main: TRect;
begin
  Result := False;
  View := GridRect;
  Main := MainRect;
  if not IntersectRect(Visible,R,View) then Exit;
  if not IntersectRect(Clip,Visible,Main) then Exit;
  // Use GDI+ GetHDC/ReleaseHDC for GDI access while Graphics is alive.
  // Explicitly intersect the source and target with the actual viewport;
  // there is never a second card or a scaled bitmap on the screen.
  DC := G.GetHDC;
  if DC = 0 then Exit;
  try
    Result := BitBlt(DC,Clip.Left,Clip.Top,Clip.Width,Clip.Height,
      Entry.Bitmap.Canvas.Handle,Clip.Left-R.Left,Clip.Top-R.Top,SRCCOPY);
  finally
    G.ReleaseHDC(DC);
  end;
end;

procedure TIPTVStudioSurface.FlushCardRasterStats;
var Path: string;
begin
  if FCardRasterLogWritten then Exit;
  FCardRasterLogWritten := True;
  Path := Trim(GetEnvironmentVariable('VLC_IPTV_A19_FRAME_LOG'));
  if Path = '' then Exit;
  // No synchronous file operations inside Render, DrawCard or ClockTick.
  try
    TFile.WriteAllText(Path+'.card-cache.csv',
      'enabled,hits,misses,builds,evictions,fallbacks,peak_pixel_bytes,disabled_after_error'+sLineBreak+
      Format('%d,%d,%d,%d,%d,%d,%d,%d',[Ord(FCardRasters<>nil),
        FCardRasterHits,FCardRasterMisses,FCardRasterBuilds,FCardRasterEvictions,
        FCardRasterFallbacks,FCardRasterPeak,Ord(FCardRasterError)])+sLineBreak,TEncoding.UTF8);
  except
    // Optional diagnostic only. Never interrupt application shutdown.
  end;
end;

const ShimmerSweep = 1500; ShimmerRest = 700; // the wave of light over what is loading

procedure TIPTVStudioSurface.DrawArtworkShimmer(G: TGPGraphics; const Art: TRect);
var State: GraphicsState; BandW, Center, Left: Integer; Ink: TColor;
    Brush: TGPLinearGradientBrush; P: Double; MS: UInt64;
begin
  if (Art.Width<2) or (Art.Height<2) then Exit;
  Ink := DP_COLOR_TEXT;
  State := G.Save;
  try
    // FPath is the rounded artwork path just produced by RoundRect.
    // Intersect, never replace, the card fragment clip used by A26.
    G.SetClip(FPath,CombineModeIntersect);
    // Calm, steady skeleton tone (no pulsing).
    var Fill := TGPSolidBrush.Create(MakeGDIColor(Ink,14));
    try G.FillRectangle(Fill,Art.Left,Art.Top,Art.Width,Art.Height); finally Fill.Free; end;
    // One soft highlight sweeps across the whole surface, so every loading
    // card shows the same continuous wave (eased, bell-shaped edges), then
    // rests briefly before the next pass.
    MS := GetTickCount64 mod (ShimmerSweep+ShimmerRest);
    if MS < ShimmerSweep then
    begin
      P := MS/ShimmerSweep;
      P := 0.5-0.5*Cos(Pi*P);
      BandW := Max(S(180),Width div 3);
      Center := Round(-BandW+(Width+2*BandW)*P);
      if PlayerIsArabic then Center := Width-Center;
      Left := Center-BandW div 2;
      if (Left < Art.Right) and (Left+BandW > Art.Left) then
      begin
        Brush := TGPLinearGradientBrush.Create(MakePoint(Left,Art.Top),
          MakePoint(Left+BandW,Art.Top),MakeGDIColor(Ink,0),MakeGDIColor(Ink,20));
        try
          Brush.SetBlendBellShape(0.5,1.0);
          G.FillRectangle(Brush,Max(Left,Art.Left),Art.Top,
            Min(Left+BandW,Art.Right)-Max(Left,Art.Left),Art.Height);
        finally Brush.Free; end;
      end;
    end;
  finally G.Restore(State); end;
end;

procedure TIPTVStudioSurface.Bone(G: TGPGraphics; const R: TRect; Radius: Integer; Owner: TWinControl);
begin
  if (R.Width<2) or (R.Height<2) then Exit;
  ShapePath(R,Radius,0);
  DrawArtworkShimmer(G,R);
  if Owner=nil then Owner := Self;
  FHost.FBoneOwner := Owner;
  FHost.FArtworkPulseTimer.Enabled := True;
end;

procedure TIPTVStudioSurface.BoneCard(G: TGPGraphics; const R: TRect; Poster, Tile: Boolean; Owner: TWinControl);
begin
  RoundRect(G,R,S(12),DP_COLOR_ELEVATED);
  var K := R.Width;
  if Tile then
  begin
    var Art := TilePicture(R,Poster);
    Bone(G,Art,S(8),Owner);
    var From := Art.Width+S(8+13);
    var Wide := R.Width-From-S(12);
    Bone(G,Side(R,From,R.Height div 2-S(17),Wide*78 div 100,S(11)),S(5),Owner);
    Bone(G,Side(R,From,R.Height div 2+S(6),Wide*46 div 100,S(9)),S(4),Owner);
    Exit;
  end;
  var Art := Rect(R.Left+S(6),R.Top+S(6),R.Right-S(6),R.Bottom-CS(36,K));
  Bone(G,Art,S(8),Owner);
  var Wide := (K-S(20))*66 div 100;
  var Near := S(10);
  if Poster then Near := (K-Wide) div 2; // where the name will stand
  Bone(G,Side(R,Near,(Art.Bottom+R.Bottom) div 2-R.Top-S(5),Wide,S(10)),S(5),Owner);
end;

// The same places as the cards that will come.
procedure TIPTVStudioSurface.DrawBoneGrid(G: TGPGraphics; const View: TRect);
var W,H,Gap: Integer; Strip: Double; Card,Fragment: TRect;
begin
  var Poster := FHost.FSection in [2,3];
  if not FHost.FLibraryGrid.Visible and (FHost.FSection<>0) then
  begin
    for var I := 0 to View.Height div S(43) do
    begin
      var R := Rect(View.Left,View.Top+I*S(43),View.Right,View.Top+I*S(43)+S(40));
      if R.Bottom>View.Bottom then Break;
      RoundRect(G,R,S(7),DP_COLOR_ELEVATED);
      Bone(G,Side(R,S(44),S(6),S(36),S(28)),S(6));
      Bone(G,Side(R,S(92),S(15),R.Width*(26+(I*7) mod 15) div 100,S(10)),S(5));
    end;
    Exit;
  end;
  if RowFlowEnabled then
  begin
    RowFlowMetrics(View,W,H,Gap,Strip);
    for var Row := 0 to (View.Height-1) div Max(1,RowFlowRowPitch) do
      for var Item := Max(0,Floor(Row*Strip/(W+Gap))-1) to Ceil(((Row+1)*Strip-Gap)/(W+Gap)) do
        if RowFlowFragment(View,W,H,Gap,Row,Item,Strip,Card,Fragment) then
        begin
          var State := G.Save;
          G.SetClip(MakeRect(Fragment.Left,Fragment.Top,Fragment.Width,Fragment.Height),CombineModeIntersect);
          BoneCard(G,Card,Poster,False);
          G.Restore(State);
        end;
    Exit;
  end;
  for var I := 0 to 63 do
  begin
    Card := CardRect(FFirstItem+I,VisibleColumns);
    if (Card.Top>=View.Bottom) or (FHost.FSection=0) and (Card.Bottom>View.Bottom) then Break;
    BoneCard(G,Card,Poster,TilesShown);
  end;
end;

procedure TIPTVStudioSurface.DrawPageLoadStatus(G: TGPGraphics; const View: TRect);
var Key, Caption: string; State: TStalkerPageState; R: TRect;
begin
  Key := FHost.ActiveStalkerPageKey;
  if (Key='') or (FHost.FStalkerPortal='') or (View.Width<S(290)) then Exit;
  State := spsIdle;
  FHost.FStalkerPageStates.TryGetValue(Key,State);
  if FHost.FLoadedStalkerCats.ContainsKey(Key) or (FHost.FStalkerPendingKey=Key) then
    Caption := Translate('Loading...')
  else if State=spsFailed then Caption := Translate('Connection failed')
  else Exit;
  R := View;
  if PlayerIsArabic then R.Right := R.Left+S(130)
  else R.Left := R.Right-S(130);
  TextAt(Caption,R,9,DP_COLOR_MUTED,False,True);
end;

procedure TIPTVStudioSurface.DrawCard(G: TGPGraphics; Index: Integer;
  const R: TRect);
var Channel: TIPTVChannel; Logo: TGPImage; Entry: TA23CardRaster;
  Key: string; RasterG: TGPGraphics; Bytes: Int64; LogoDrawn, Painted,
    RepeatedSize: Boolean; LastSeen: UInt64;
  function Part(const Value: string): string;
  begin Result := IntToStr(Length(Value))+':'+Value; end;
  procedure MarkArtwork;
  begin
    if LogoDrawn then FHost.MeasureArtwork(Channel,'drawn');
    if LogoDrawn and (FHost.FArtworkRendered<>nil) then
      if not FHost.FArtworkRendered.ContainsKey(Channel) then
        FHost.FArtworkRendered.Add(Channel,GetTickCount64);
  end;
begin
  if (Index<0) or (Index>=FHost.FFilteredChannels.Count) then Exit;
  Channel := FHost.FFilteredChannels[Index];
  FHost.MeasureArtwork(Channel,'eligible');
  LogoDrawn := False;
  Painted := False;
  Logo := nil;
  // Do not cache placeholders. Preserve the existing asynchronous request
  // and retry semantics; only complete artwork becomes a reusable raster.
  if FCardRasterEnabled and (FCardRasters<>nil) and
     (FHost.FLogoCache<>nil) and (Channel.LogoUrl<>'') and
     (R.Width>0) and (R.Height>S(55)) and
     FHost.FLogoCache.TryGetValue(Channel.LogoUrl,Logo) and (Logo<>nil) then
  begin
    Bytes := Int64(R.Width)*R.Height*4;
    if (Bytes>0) and (Bytes<=2*1024*1024) then
    begin
      // No viewport X/Y in the key: movement can reuse the same pixels.
      // Size, DPI, language, font, theme, selection, favorite, rating,
      // media kind and artwork object all participate in invalidation.
      Key := Format('%d,%d,%d,%d,%d,%d,%d,%d,%d,',[
        R.Width,R.Height,CurrentPPI,Ord(PlayerIsArabic),Ord(PlayerLightTheme),
        Ord(Index=FHost.lstChannels.ItemIndex),Ord(Channel.IsFavorite),
        NativeUInt(Logo),NativeUInt(Channel)])+
        Part(PlayerUIFont)+Part(Channel.Name)+Part(Channel.LogoUrl)+
        Part(ClassifyMediaKind(Channel))+
        Part(FloatToStr(Channel.Rating,TFormatSettings.Invariant));
      Inc(FCardRasterUse);
      try
      if FCardRasters.TryGetValue(Key,Entry) then
      begin
        Entry.LastUse := FCardRasterUse;
        Painted := TryBlitCardRaster(G,Entry,R);
        if Painted then Inc(FCardRasterHits);
      end
      else
      begin
        Inc(FCardRasterMisses);
        // Admit only a size that occurred on the preceding render. A live
        // resize may visit dozens of one-off widths; do not allocate for them.
        RepeatedSize := FCardRasterSeen.TryGetValue(Key,LastSeen) and
          (LastSeen+1=FCardRasterFrame);
        if FCardRasterSeen.Count >= 128 then FCardRasterSeen.Clear;
        FCardRasterSeen.AddOrSetValue(Key,FCardRasterFrame);
        if RepeatedSize and ReserveCardRaster(Bytes) then
        begin
          Entry := TA23CardRaster.Create;
          try
            // Render the original card at its exact pixel size and local
            // origin, using the same rounded corners, Cairo/Segoe text,
            // artwork aspect ratio, heart, rating and selection state.
            Entry.Bitmap := TBitmap.Create;
            Entry.Bitmap.PixelFormat := pf32bit;
            Entry.Bitmap.SetSize(R.Width,R.Height);
            Entry.Bitmap.Canvas.Brush.Color := DP_COLOR_SURFACE;
            Entry.Bitmap.Canvas.FillRect(Rect(0,0,R.Width,R.Height));
            RasterG := TGPGraphics.Create(Entry.Bitmap.Canvas.Handle);
            try
              RasterG.SetSmoothingMode(SmoothingModeAntiAlias); RasterG.SetSmoothingMode(SmoothingModeAntiAlias8x8);
              DrawCardCore(RasterG,Entry.Bitmap.Canvas,Index,
                Rect(0,0,R.Width,R.Height),LogoDrawn);
            finally
              RasterG.Free;
            end;
            if LogoDrawn then
            begin
              Entry.Bytes := Bytes;
              Entry.LastUse := FCardRasterUse;
              Painted := TryBlitCardRaster(G,Entry,R);
              if Painted then
              begin
                FCardRasters.Add(Key,Entry);
                Entry := nil;
                Inc(FCardRasterBytes,Bytes);
                if FCardRasterBytes>FCardRasterPeak then
                  FCardRasterPeak:=FCardRasterBytes;
                Inc(FCardRasterBuilds);
              end;
            end;
          finally
            Entry.Free;
          end;
        end;
      end;
      except
        on E: Exception do
        begin
          // An experimental raster failure must not break the A22 paint path.
          FCardRasterError := True;
          FCardRasterEnabled := False;
          Painted := False;
          ClearCardRasters;
        end;
      end;
      if Painted then
      begin
        LogoDrawn := True;
        MarkArtwork;
        Exit;
      end;
      Inc(FCardRasterFallbacks);
    end;
  end;
  // A22 path remains intact, including all placeholder/loading behavior.
  DrawCardCore(G,FBuffer.Canvas,Index,R,LogoDrawn);
  MarkArtwork;
end;

// A copy of the logo (at most 400 px long side) without uniform white, black
// or transparent margins. Coloured backgrounds belong to the design and stay.
function TrimmedLogoBitmap(Logo: TGPImage): TGPBitmap;
var
  Data: TBitmapData; BW, BH, L, T, Rt, B: Integer; Ref: Cardinal; RefClear: Boolean;
  function Px(X, Y: Integer): Cardinal;
  begin Result := PCardinal(NativeUInt(Data.Scan0) + NativeUInt(Y*Data.Stride + X*4))^; end;
  function Matches(P: Cardinal): Boolean;
  begin
    if RefClear then Exit((P shr 24) < 40);
    Result := ((P shr 24) >= 200) and
      (Abs(Integer((P shr 16) and $FF) - Integer((Ref shr 16) and $FF)) <= 28) and
      (Abs(Integer((P shr 8) and $FF) - Integer((Ref shr 8) and $FF)) <= 28) and
      (Abs(Integer(P and $FF) - Integer(Ref and $FF)) <= 28);
  end;
  function RowClear(Y: Integer): Boolean;
  begin
    for var X := L to Rt do if not Matches(Px(X, Y)) then Exit(False);
    Result := True;
  end;
  function ColClear(X: Integer): Boolean;
  begin
    for var Y := T to B do if not Matches(Px(X, Y)) then Exit(False);
    Result := True;
  end;
  // A picture with its own rounded corners goes on into them: the card rounds
  // it again, and two different roundings look like a frame around it.
  procedure SquareCorners;
  const Reach = 4; // a corner is at most this part of a side
    procedure Fill(Y, FromX, Step: Integer);
    begin
      var Limit := (Rt-L+1) div Reach;
      var N := 0;
      while (N<Limit) and ((Px(FromX+N*Step,Y) shr 24)<250) do Inc(N);
      if (N=0) or (N>=Limit) then Exit;
      var Ink := Px(FromX+Min(N+2,Limit)*Step,Y);
      for var I := 0 to N+1 do
        PCardinal(NativeUInt(Data.Scan0)+NativeUInt(Y*Data.Stride+(FromX+I*Step)*4))^ := Ink or $FF000000;
    end;
  begin
    if (Rt-L<24) or (B-T<16) then Exit;
    if Result.LockBits(MakeRect(0,0,BW,BH),ImageLockModeRead or ImageLockModeWrite,PixelFormat32bppARGB,Data)<>Ok then Exit;
    try
      if ((Px(L,T) shr 24)>=250) and ((Px(Rt,B) shr 24)>=250) then Exit;
      // Solid between the corners on all four sides, or it is a free drawing.
      for var I := 0 to 8 do
      begin
        var X := L+(Rt-L)*(I+4) div 16;
        var Y := T+(B-T)*(I+4) div 16;
        if ((Px(X,T+1) shr 24)<230) or ((Px(X,B-1) shr 24)<230) or
           ((Px(L+1,Y) shr 24)<230) or ((Px(Rt-1,Y) shr 24)<230) then Exit;
      end;
      for var Y := T to B do begin Fill(Y,L,1); Fill(Y,Rt,-1); end;
    finally Result.UnlockBits(Data); end;
  end;
begin
  var Ratio := Min(1.0, 400 / Max(Logo.GetWidth, Logo.GetHeight));
  BW := Max(1, Round(Logo.GetWidth*Ratio)); BH := Max(1, Round(Logo.GetHeight*Ratio));
  Result := TGPBitmap.Create(BW, BH, PixelFormat32bppARGB);
  var Raster := TGPGraphics.Create(Result);
  try
    Raster.Clear(0);
    Raster.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    Raster.SetPixelOffsetMode(PixelOffsetModeHalf);
    Raster.DrawImage(Logo, 0, 0, BW, BH);
  finally Raster.Free; end;
  if (BW < 16) or (BH < 16) then Exit;
  if Result.LockBits(MakeRect(0, 0, BW, BH), ImageLockModeRead, PixelFormat32bppARGB, Data) <> Ok then Exit;
  try
    Ref := Px(0, 0);
    RefClear := (Ref shr 24) < 40;
    var Lum := ((Ref shr 16) and $FF) + ((Ref shr 8) and $FF) + (Ref and $FF);
    if not RefClear and (Lum > 90) and (Lum < 3*225) then Exit; // coloured: keep
    L := 0; T := 0; Rt := BW - 1; B := BH - 1;
    while (T < B) and RowClear(T) do Inc(T);
    while (B > T) and RowClear(B) do Dec(B);
    while (L < Rt) and ColClear(L) do Inc(L);
    while (Rt > L) and ColClear(Rt) do Dec(Rt);
  finally Result.UnlockBits(Data); end;
  SquareCorners;
  // Nothing to trim, or (almost) nothing left: keep the whole logo.
  if ((L = 0) and (T = 0) and (Rt = BW-1) and (B = BH-1)) or (Rt-L < 12) or (B-T < 12) then Exit;
  var Trimmed := Result.Clone(L, T, Rt-L+1, B-T+1, PixelFormat32bppARGB);
  if Assigned(Trimmed) and (Trimmed.GetLastStatus = Ok) then
  begin Result.Free; Result := Trimmed; end
  else Trimmed.Free;
end;

procedure TIPTVStudioSurface.EvictPosterRaster(const KeepUrl: string);
begin
  // Evict one raster, never the entire cache inside an animation, and never
  // one of the card being drawn (its bitmaps are in use).
  if FPosterCache.Count < IPTVPosterEntryLimit then Exit;
  for var Candidate in FPosterCache.Keys do
  begin
    var Mark := Candidate.LastIndexOf('|');
    if (Mark>0) and not Candidate.StartsWith(KeepUrl + '|') and
       not FHost.FArtworkVisible.ContainsKey(Candidate.Substring(0,Mark)) then
    begin
      FPosterCache.Remove(Candidate);
      Exit;
    end;
  end;
  for var Candidate in FPosterCache.Keys do
    if not Candidate.StartsWith(KeepUrl + '|') then
    begin
      FPosterCache.Remove(Candidate);
      Exit;
    end;
end;

// Beside a solid picture of another shape its own edge colours go on, so the
// card reads as one picture instead of a picture in a frame.
procedure TIPTVStudioSurface.DrawEdgeBackdrop(G: TGPGraphics; const Url: string;
  Picture: TGPBitmap; const Inner: TGPRect; const Art: TRect; Beside: Boolean);
const Along = 12;
var Edges: TGPBitmap; Name: string;
begin
  Name := Url + IfThen(Beside,'|edges-x','|edges-y');
  if not FPosterCache.TryGetValue(Name, Edges) then
  begin
    EvictPosterRaster(Url);
    if Beside then Edges := TGPBitmap.Create(4,Along,PixelFormat32bppARGB)
    else Edges := TGPBitmap.Create(Along,4,PixelFormat32bppARGB);
    for var Far := 0 to 1 do
      for var I := 0 to Along-1 do
      begin
        var R, Gr, B, N: Integer;
        R := 0; Gr := 0; B := 0; N := 0;
        var Length_ := Inner.Width;
        if Beside then Length_ := Inner.Height;
        var P := I*Length_ div Along;
        while P<(I+1)*Length_ div Along do
        begin
          for var Depth := 0 to 2 do
          begin
            var Dot: TGPColor := 0;
            if Beside then Picture.GetPixel(Inner.X+Far*(Inner.Width-1)+(1-2*Far)*Depth,Inner.Y+P,Dot)
            else Picture.GetPixel(Inner.X+P,Inner.Y+Far*(Inner.Height-1)+(1-2*Far)*Depth,Dot);
            Inc(R,GetRed(Dot)); Inc(Gr,GetGreen(Dot)); Inc(B,GetBlue(Dot)); Inc(N);
          end;
          Inc(P);
        end;
        N := Max(1,N);
        for var Twin := 0 to 1 do
          if Beside then Edges.SetPixel(Far*2+Twin,I,MakeColor(255,R div N,Gr div N,B div N))
          else Edges.SetPixel(I,Far*2+Twin,MakeColor(255,R div N,Gr div N,B div N));
      end;
    FPosterCache.Add(Name, Edges);
  end;
  var W := Integer(Edges.GetWidth); var H := Integer(Edges.GetHeight);
  var Texture := TGPTextureBrush.Create(Edges, WrapModeTileFlipXY);
  try
    Texture.ScaleTransform(Art.Width/W, Art.Height/H);
    Texture.TranslateTransform(Art.Left, Art.Top, MatrixOrderAppend);
    G.SetInterpolationMode(InterpolationModeHighQualityBilinear);
    G.FillPath(Texture, FPath);
  finally Texture.Free; end;
end;

// What a picture is like at its edges and in its colours, looked at once.
function TIPTVStudioSurface.LookOf(const Name: string; Picture: TGPBitmap): TArtLook;
const Steps = 14;
type TSide = array[0..Steps-1] of TGPColor;
var W, H: Integer;

  function Apart(A, B: TGPColor): Integer;
  begin
    Result := Max(Abs(GetRed(A)-GetRed(B)),Max(Abs(GetGreen(A)-GetGreen(B)),Abs(GetBlue(A)-GetBlue(B))));
  end;

  // 0 left, 1 right, 2 top, 3 bottom; Depth in hundredths of the size.
  function SideAt(Which, Depth: Integer): TSide;
  begin
    for var I := 0 to Steps-1 do
    begin
      var Along := (2*I+1);
      var X := W*Along div (2*Steps);
      var Y := H*Along div (2*Steps);
      case Which of
        0: X := 1+W*Depth div 100;
        1: X := W-2-W*Depth div 100;
        2: Y := 1+H*Depth div 100;
      else Y := H-2-H*Depth div 100;
      end;
      Result[I] := 0;
      Picture.GetPixel(EnsureRange(X,0,W-1),EnsureRange(Y,0,H-1),Result[I]);
    end;
  end;

  // Quiet along the edge and just inside it: it can go on unnoticed.
  function Quiet(Which: Integer): Boolean;
  begin
    var Edge := SideAt(Which,0);
    var Within := SideAt(Which,7);
    for var I := 0 to Steps-1 do
      if (Apart(Edge[I],Within[I])>16) or ((I>0) and (Apart(Edge[I],Edge[I-1])>22)) then Exit(False);
    Result := True;
  end;

begin
  if FLooks.TryGetValue(Name,Result) then Exit;
  Result := Default(TArtLook);
  W := Picture.GetWidth; H := Picture.GetHeight;
  Result.Solid := (W>=8) and (H>=8);
  if Result.Solid then
    for var Which := 0 to 3 do
      for var Dot in SideAt(Which,0) do
        if GetAlpha(Dot)<245 then Result.Solid := False;
  Result.WideOn := Result.Solid and Quiet(0) and Quiet(1);
  Result.TallOn := Result.Solid and Quiet(2) and Quiet(3);
  var R: Int64 := 0; var Gr: Int64 := 0; var B: Int64 := 0; var N: Int64 := 0;
  for var Y := 0 to 17 do
    for var X := 0 to 17 do
    begin
      var Dot: TGPColor := 0;
      Picture.GetPixel(W*(2*X+1) div 36,H*(2*Y+1) div 36,Dot);
      if GetAlpha(Dot)<90 then Continue;
      // Colour counts for more than grey: the tile takes the tone of the club.
      var Strong := 8+Max(GetRed(Dot),Max(GetGreen(Dot),GetBlue(Dot)))-Min(GetRed(Dot),Min(GetGreen(Dot),GetBlue(Dot)));
      Inc(R,GetRed(Dot)*Strong); Inc(Gr,GetGreen(Dot)*Strong); Inc(B,GetBlue(Dot)*Strong); Inc(N,Strong);
    end;
  N := Max(1,N);
  Result.Tone := RGB(R div N,Gr div N,B div N);
  Result.Light := Round((R*0.3+Gr*0.59+B*0.11)/N);
  if FLooks.Count>4000 then FLooks.Clear;
  FLooks.AddOrSetValue(Name,Result);
end;

// A picture on its tile, whatever its shape. It fills the tile when the
// shapes agree; its own quiet edge goes on when it has one; otherwise it lies
// whole, with rounded corners, on a tile in its own tone. Never cut, never a
// blurred copy beside it.
function TIPTVStudioSurface.DrawPicture(G: TGPGraphics; const Url: string; Logo: TGPImage;
  const Art: TRect; Radius: Integer; Poster: Boolean): Boolean;
var Tile: TGPBitmap;
begin
  Result := False;
  if (Art.Width<2) or (Art.Height<2) then Exit;
  var Name := Url+IfThen(Poster,'|poster','|live-cover');
  // A poster comes from its worker already in this size: no second copy of it.
  if Poster and (Logo is TGPBitmap) and (Logo.GetWidth<=480) and (Logo.GetHeight<=720) then Tile := TGPBitmap(Logo)
  else if not FPosterCache.TryGetValue(Name,Tile) then
  begin
    EvictPosterRaster(Url);
    if not Poster then Tile := TrimmedLogoBitmap(Logo)
    else
    begin
      var Down: Single := Min(1.0,Min(440/Logo.GetWidth,660/Logo.GetHeight));
      Tile := TGPBitmap.Create(Max(1,Round(Logo.GetWidth*Down)),Max(1,Round(Logo.GetHeight*Down)),PixelFormat32bppARGB);
      var Raster := TGPGraphics.Create(Tile);
      try
        Raster.Clear(0);
        Raster.SetInterpolationMode(InterpolationModeHighQualityBicubic);
        Raster.SetPixelOffsetMode(PixelOffsetModeHalf);
        Raster.DrawImage(Logo,0,0,Integer(Tile.GetWidth),Integer(Tile.GetHeight));
      finally Raster.Free; end;
    end;
    FPosterCache.Add(Name,Tile);
  end;
  var TW: Single := Tile.GetWidth; var TH: Single := Tile.GetHeight;
  if (TW<1) or (TH<1) then Exit;
  var Look := LookOf(Name,Tile);
  var Contain: Single := Min(Art.Width/TW,Art.Height/TH);
  var Cover: Single := Max(Art.Width/TW,Art.Height/TH);
  var Beside := Art.Width*TH>Art.Height*TW; // free room left and right of it
  var Place := Art;
  var Round_ := Radius;
  var Fit := Contain;
  if (Look.Solid or Poster) and (Contain/Cover>=IfThen(Poster,78,91)/100) then Fit := Cover
  else if Look.Solid and (Beside and Look.WideOn or not Beside and Look.TallOn) and (Contain<=2.6) then
  begin
    ShapePath(Art,Radius,0);
    DrawEdgeBackdrop(G,Url,Tile,MakeRect(0,0,Integer(Tile.GetWidth),Integer(Tile.GetHeight)),Art,Beside);
    Round_ := -1;
  end
  else
  begin
    var Colour := Max(GetRValue(Look.Tone),Max(GetGValue(Look.Tone),GetBValue(Look.Tone)))-
      Min(GetRValue(Look.Tone),Min(GetGValue(Look.Tone),GetBValue(Look.Tone)));
    var Plate := MixColor(DP_COLOR_ELEVATED,Look.Tone,IfThen(Colour<24,14,34)/100); // a white sign makes no grey tile
    // A dark sign needs a light tile and the other way round.
    if not Look.Solid then
      if (Look.Light<72) and not PlayerLightTheme then Plate := MixColor(RGB(204,208,214),Look.Tone,0.12)
      else if (Look.Light>196) and PlayerLightTheme then Plate := MixColor(RGB(74,80,90),Look.Tone,0.12);
    ShapePath(Art,Radius,0);
    var Shade := TGPLinearGradientBrush.Create(MakePoint(Art.Left,Art.Top-1),MakePoint(Art.Left,Art.Bottom+1),
      MakeGDIColor(MixColor(Plate,clWhite,0.05)),MakeGDIColor(MixColor(Plate,clBlack,0.14)));
    try G.FillPath(Shade,FPath); finally Shade.Free; end;
    var RoomX: Single := Art.Width*IfThen(Look.Solid,90,76)/100;
    var RoomY: Single := Art.Height*IfThen(Look.Solid,86,70)/100;
    Fit := Min(2.4,Min(RoomX/TW,RoomY/TH));
    Round_ := IfThen(Look.Solid,Max(S(4),Radius*3 div 4),0);
  end;
  var W: Single := TW*Fit; var H: Single := TH*Fit;
  var X: Single := Art.Left+(Art.Width-W)/2; var Y: Single := Art.Top+(Art.Height-H)/2;
  if Fit<>Cover then
    Place := Rect(Round(X),Round(Y),Round(X+W),Round(Y+H));
  IntersectRect(Place,Place,Art);
  if Place.IsEmpty then Exit;
  G.SetInterpolationMode(InterpolationModeHighQualityBilinear);
  if Round_=0 then
  begin
    G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    Exit(G.DrawImage(Tile,MakeRect(X,Y,W,H))=Ok);
  end;
  var SavedClip := G.Save;
  var Brush := TGPTextureBrush.Create(Tile,WrapModeTileFlipXY);
  try
    if Round_<0 then
    begin
      // The outline of the tile, only as far as the picture goes.
      G.SetClip(MakeRect(Place.Left,Place.Top,Place.Width,Place.Height),CombineModeIntersect);
      ShapePath(Art,Radius,0);
    end
    else ShapePath(Place,Round_,0);
    Brush.ScaleTransform((Place.Width+IfThen(Fit=Cover,W-Place.Width,0))/TW,(Place.Height+IfThen(Fit=Cover,H-Place.Height,0))/TH);
    if Fit=Cover then Brush.TranslateTransform(X,Y,MatrixOrderAppend)
    else Brush.TranslateTransform(Place.Left,Place.Top,MatrixOrderAppend);
    Result := G.FillPath(Brush,FPath)=Ok;
  finally
    Brush.Free;
    G.Restore(SavedClip);
  end;
end;

procedure TIPTVStudioSurface.DrawCardCore(G: TGPGraphics; Target: TCanvas;
  Index: Integer; const R: TRect; out LogoDrawn: Boolean);
var
  Channel: TIPTVChannel;
  Art, LabelR, BadgeR, HeartR: TRect;
  Logo: TGPImage;
  HasLogo: Boolean;
  StarText: string;
  IsPoster: Boolean;
begin
  LogoDrawn := False;
  if (FShelfChannel=nil) and ((Index < 0) or (Index >= FHost.FFilteredChannels.Count)) then Exit;
  Channel := FShelfChannel;
  if Channel=nil then Channel := FHost.FFilteredChannels[Index];
  if (Channel=FHost.FIndexedPlaceholder) and (Channel.Name=Translate('Loading...')) then
  begin
    BoneCard(G,R,not SameText(ClassifyMediaKind(Channel),'Live TV'),TilesShown);
    Exit;
  end;
  var Hot := (FHoverCard=Index) and (FShelfChannel=nil) or (FHoverShelf=Index) and (FShelfChannel<>nil);
  var Chosen := (FShelfChannel=nil) and (FHost.FSection<>0) and (Index=FHost.lstChannels.ItemIndex);
  IsPoster := not SameText(ClassifyMediaKind(Channel),'Live TV');
  // One calm step for the pointer, one for the choice; never an outline.
  if Chosen then RoundRect(G,R,S(12),SelectedFill(Ord(Hot)))
  else if Hot then RoundRect(G,R,S(12),MixColor(DP_COLOR_ELEVATED,DP_COLOR_TEXT,0.06))
  else RoundRect(G,R,S(12),DP_COLOR_ELEVATED);
  var Tiled := TilesShown and (FShelfChannel=nil);
  var K := R.Width; // all of the card grows with it
  if Tiled then Art := TilePicture(R,IsPoster)
  else Art := Rect(R.Left+S(6),R.Top+S(6),R.Right-S(6),R.Bottom-CS(36,K));
  var ArtRadius := S(8);
  if Art.Height <= 0 then Exit;
  Logo := nil;
  if Assigned(FHost.FLogoCache) and (Channel.LogoUrl<>'') then
    FHost.FLogoCache.TryGetValue(Channel.LogoUrl,Logo);
  HasLogo := Assigned(Logo) and (Logo.GetWidth > 0) and (Logo.GetHeight > 0);
  if HasLogo then LogoDrawn := DrawPicture(G,Channel.LogoUrl,Logo,Art,ArtRadius,IsPoster)
  else if Channel.LogoUrl <> '' then
  begin
    if FHost.ArtworkIsLoading(Channel.LogoUrl) then
    begin
      if not FNav.Active and not FReflow.Active and (FHost.FArtworkWorkers<IPTVArtworkWorkerLimit) and
         FHost.ArtworkMayRequest(Channel.LogoUrl) then FHost.ScheduleArtwork;
      DrawArtworkShimmer(G,Art);
    end
    else
      DrawNameArt(G,Target,Channel.Name,Art,ArtRadius);
  end
  else DrawNameArt(G,Target,Channel.Name,Art,ArtRadius);
  if Hot then
  begin
    // Played by one press on the disc in the middle.
    var DiscSize := CS(IfThen(Tiled,36,42),K);
    var Disc := Bounds(Art.CenterPoint.X-DiscSize div 2,Art.CenterPoint.Y-DiscSize div 2,DiscSize,DiscSize);
    // The same quiet glass as the quality chip, a little firmer under the pointer.
    RoundRect(G,Disc,DiscSize div 2,clBlack,clNone,IfThen(FHoverPlay,175,130));
    DrawUiGlyph(G,ugPlaySolid,Disc.CenterPoint.X+S(1),Disc.CenterPoint.Y,DiscSize*18 div 42,MakeColor(IfThen(FHoverPlay,255,225),255,255,255));
  end;
  if Tiled then DrawTileWords(G,Target,Channel,R,Art)
  else
  begin
    LabelR := Rect(R.Left+S(10),Art.Bottom+S(2),R.Right-S(10),R.Bottom-S(3));
    TextAtCanvas(Target, Channel.Name,LabelR,CardPt(9,K),DP_COLOR_TEXT,Chosen,IsPoster);
  end;
  if not Tiled and IsPoster and (Channel.Rating > 0) then
  begin
    BadgeR := CardActionRect(R,False);
    var Gold := RGB(248,201,93);
    RoundRect(G,BadgeR,CS(10,K),RGB(28,25,19),clNone,205);
    StarText := FormatFloat('0.0',Channel.Rating, TFormatSettings.Invariant);
    DrawPremiumGlyph(G, pgStar, BadgeR.Left+CS(13,K),
      (BadgeR.Top+BadgeR.Bottom)/2, CS(12,K),
      MakeGDIColor(Gold), True);
    TextAtCanvas(Target, StarText,Rect(BadgeR.Left+CS(22,K),BadgeR.Top,
      BadgeR.Right-S(3),BadgeR.Bottom),CardPt(8,K),Gold,True,True);
  end;
  if not Tiled and not IsPoster and (Channel.QualityRank>=2) then
  begin
    // Quiet glass on the picture; the name keeps its whole line.
    BadgeR := CardActionRect(R,False);
    BadgeR.Right := BadgeR.Left+CS(43,K);
    RoundRect(G,BadgeR,CS(6,K),clBlack,clNone,130);
    TextAtCanvas(Target,Channel.QualityLabel,BadgeR,CardPt(8,K),clWhite,True,True);
  end;
  // The heart waits for the pointer unless it is already given.
  if (FShelfChannel<>nil) or not (Hot or Channel.IsFavorite) then Exit;
  HeartR := CardActionRect(R,True);
  var HeartHot := Hot and FHoverHeart;
  var HeartSize := CS(IfThen(HeartHot,19,17),K);
  // The heart sits on the artwork. Light theme draws its dark glyph on a soft
  // white disc so it stays readable on dark posters; dark keeps its look.
  if PlayerLightTheme then
  begin
    if HeartHot then RoundRect(G,HeartR,S(12),clWhite,clNone,245)
    else RoundRect(G,HeartR,S(12),clWhite,clNone,190);
  end
  else if HeartHot then
    RoundRect(G,HeartR,S(12),RGB(28,25,19),clNone,205);
  if Channel.IsFavorite then
    DrawPremiumGlyph(G,pgHeart,(HeartR.Left+HeartR.Right)/2,
      (HeartR.Top+HeartR.Bottom)/2,HeartSize,MakeGDIColor(RGB(231,49,73)),True)
  else
    DrawPremiumGlyph(G,pgHeart,(HeartR.Left+HeartR.Right)/2,
      (HeartR.Top+HeartR.Bottom)/2,HeartSize,MakeGDIColor(IfThen(PlayerLightTheme,DP_COLOR_TEXT,clWhite)));
end;

// Instead of a missing picture: the first letters on a quiet colour that
// belongs to the name.
procedure TIPTVStudioSurface.DrawNameArt(G: TGPGraphics; Target: TCanvas; const Name: string; const Art: TRect; Radius: Integer);

  function Tone(Hue: Single; Light: Single): TColor;
    function Part(Shift: Single): Byte;
    begin
      var X := Frac(Hue+Shift)*6;
      var V := EnsureRange(Abs(X-3)-1,0.0,1.0);
      Result := Round(255*EnsureRange(Light*(0.68+0.32*V*1.6),0,1));
    end;
  begin
    Result := RGB(Part(0),Part(2/3),Part(1/3));
  end;

begin
  var Sum: Cardinal := 7;
  for var Letter in Name do Sum := (Sum*31+Ord(Letter)) and $FFFFFF;
  var Hue: Single := (Sum mod 360)/360;
  var High_ := IfThen(PlayerLightTheme,86,34)/100;
  ShapePath(Art,Radius,0);
  var Shade := TGPLinearGradientBrush.Create(MakePoint(Art.Left,Art.Top-1),MakePoint(Art.Left,Art.Bottom+1),
    MakeGDIColor(Tone(Hue,High_)),MakeGDIColor(Tone(Hue,High_*IfThen(PlayerLightTheme,88,58)/100)));
  try G.FillPath(Shade,FPath); finally Shade.Free; end;
  var Letters := '';
  var Fresh := True;
  for var Letter: Char in Name do
  begin
    if Letter.IsLetter and Fresh then Letters := Letters+Letter.ToUpper;
    Fresh := not Letter.IsLetterOrDigit;
    if Length(Letters)=2 then Break;
  end;
  if Letters='' then Letters := Copy(Trim(Name),1,2);
  TextAtCanvas(Target,Letters,Art,IfThen(Art.Height>S(130),26,20),IfThen(PlayerLightTheme,RGB(70,78,88),RGB(214,220,228)),True,True);
end;

// A pane of glass: a little lighter towards its top, without a rim or a
// shadow on dark (owner). Leaves its shape in FPath.
procedure TIPTVStudioSurface.DrawGlass(G: TGPGraphics; const R: TRect; Radius: Integer; Lit: Boolean);
begin
  if PlayerLightTheme then
  begin
    ShapePath(R,Radius,0.5);
    FBrush.SetColor(MakeGDIColor(IfThen(Lit,DP_COLOR_HOVER,DP_COLOR_ELEVATED)));
    G.FillPath(FBrush,FPath);
    FPen.SetColor(CardLine);
    FPen.SetWidth(1);
    G.DrawPath(FPen,FPath);
    Exit;
  end;
  RoundRect(G,R,Radius,IfThen(Lit,DP_COLOR_HOVER,DP_COLOR_ELEVATED),clNone);
  var Shine := TGPLinearGradientBrush.Create(MakePoint(R.Left,R.Top-1),MakePoint(R.Left,R.Bottom+1),
    MakeGDIColor(clWhite,13),MakeGDIColor(clWhite,0));
  try G.FillPath(Shine,FPath); finally Shine.Free; end;
end;

// What was watched last, on frosted glass over its own picture.
procedure TIPTVStudioSurface.DrawContinue(G: TGPGraphics; const Hero: TRect);
begin
  var Channel := FHost.FFeaturedChannel;
  var Logo: TGPImage := nil;
  if (Channel.LogoUrl<>'') and Assigned(FHost.FLogoCache) then FHost.FLogoCache.TryGetValue(Channel.LogoUrl,Logo);
  if (Logo<>nil) and ((Logo.GetWidth=0) or (Logo.GetHeight=0)) then Logo := nil;
  if (Logo=nil) and (Channel.LogoUrl<>'') then FHost.EnsureChannelLogoAsync(Channel.LogoUrl);
  if Logo=nil then DrawGlass(G,Hero,S(16),False);
  if Logo<>nil then
  begin
    var Key := Format('%s|%dx%d|%d%d',[Channel.LogoUrl,Hero.Width,Hero.Height,Ord(FHoverContinue),Ord(PlayerLightTheme)]);
    if Key<>FFrostKey then
    begin
      // Down to a few points and up again in two steps: out of focus, for
      // next to nothing.
      FreeAndNil(FFrost);
      FFrostKey := Key;
      var Tiny := TGPBitmap.Create(14,5,PixelFormat32bppPARGB);
      var Middle := TGPBitmap.Create(112,40,PixelFormat32bppPARGB);
      try
        var Part: Single := Min(Logo.GetHeight,Logo.GetWidth*Hero.Height/Hero.Width);
        var Shrink := TGPGraphics.Create(Tiny);
        try
          Shrink.Clear(MakeGDIColor(DP_COLOR_ELEVATED));
          Shrink.SetInterpolationMode(InterpolationModeHighQualityBilinear);
          Shrink.DrawImage(Logo,MakeRect(Single(0),0,14,5),0,(Logo.GetHeight-Part)/2,Logo.GetWidth,Part,UnitPixel);
        finally Shrink.Free; end;
        // Larger than its place each time: the soft rim of a stretch stays out.
        var Grow := TGPGraphics.Create(Middle);
        try
          Grow.SetInterpolationMode(InterpolationModeHighQualityBicubic);
          Grow.SetPixelOffsetMode(PixelOffsetModeHalf);
          Grow.DrawImage(Tiny,MakeRect(Single(-20),-16,152,72));
        finally Grow.Free; end;
        FFrost := TGPBitmap.Create(Hero.Width,Hero.Height,PixelFormat32bppPARGB);
        Grow := TGPGraphics.Create(FFrost);
        // Calm under the words, clearer towards the far end.
        var A := 244; var B := IfThen(FHoverContinue,160,188);
        if PlayerIsArabic then begin A := B; B := 244; end;
        var Veil := TGPLinearGradientBrush.Create(MakePoint(-1,0),MakePoint(Hero.Width+1,0),
          MakeGDIColor(DP_COLOR_ELEVATED,A),MakeGDIColor(DP_COLOR_ELEVATED,B));
        try
          Grow.Clear(MakeGDIColor(DP_COLOR_ELEVATED));
          Grow.SetInterpolationMode(InterpolationModeHighQualityBilinear);
          Grow.SetPixelOffsetMode(PixelOffsetModeHalf);
          Grow.DrawImage(Middle,MakeRect(Single(-Hero.Width/28),-Hero.Height/10,Hero.Width*30/28,Hero.Height*12/10));
          Grow.FillRectangle(Veil,0,0,Hero.Width,Hero.Height);
        finally Veil.Free; Grow.Free; end;
      finally Middle.Free; Tiny.Free; end;
    end;
    // Filled once: no trace of the picture around the corners.
    ShapePath(Hero,S(16),0);
    var Picture := TGPTextureBrush.Create(FFrost,WrapModeTileFlipXY);
    try
      Picture.TranslateTransform(Hero.Left,Hero.Top);
      G.FillPath(Picture,FPath);
    finally Picture.Free; end;
  end;

  var Art := HomeHeroArtRect;
  if (Logo=nil) and FHost.ArtworkIsLoading(Channel.LogoUrl) then Bone(G,Art,S(9))
  else if Logo=nil then DrawNameArt(G,FBuffer.Canvas,Channel.Name,Art,S(9))
  else
    DrawPicture(G,Channel.LogoUrl,Logo,Art,S(9),not SameText(ClassifyMediaKind(Channel),'Live TV'));

  // The round button at the far end.
  var Disc := Side(Hero,Hero.Width-S(24+52),(Hero.Height-S(52)) div 2,S(52),S(52));
  if FHoverContinue then
  begin
    var Halo := Disc;
    InflateRect(Halo,S(6),S(6));
    RoundRect(G,Halo,S(32),DP_COLOR_ACCENT,clNone,52);
  end;
  RoundRect(G,Disc,S(26),DP_COLOR_ACCENT,clNone);
  DrawUiGlyph(G,ugPlaySolid,Disc.CenterPoint.X+S(1),Disc.CenterPoint.Y,S(24),MakeGDIColor(DP_COLOR_BG));

  var From := S(14)+Art.Width+S(20);
  var Wide := Hero.Width-From-S(24+52+20);
  var Meta := FHost.FHeroMeta.Caption;
  if Meta='' then Meta := Channel.Synopsis;
  if Meta='' then Meta := Channel.Group;
  var Done: Double := 0;
  if Channel.Indexed and (Channel.LibraryEntry.DurationMS>0) then
    Done := EnsureRange(Channel.LibraryEntry.PositionMS/Channel.LibraryEntry.DurationMS,0.0,1.0);
  var Y := (Hero.Height-S(74+IfThen(Done>0,16,0))) div 2;
  TextAt(Translate('Continue watching'),Side(Hero,From,Y,Wide,S(20)),9,DP_COLOR_ACCENT);
  TextAt(Channel.Name,Side(Hero,From,Y+S(20),Wide,S(32)),15,DP_COLOR_TEXT,True);
  TextAt(Meta,Side(Hero,From,Y+S(52),Wide,S(20)),9,DP_COLOR_MUTED);
  if Done>0 then
  begin
    var Line := Min(Wide,S(320));
    RoundRect(G,Side(Hero,From,Y+S(82),Line,S(4)),S(2),DP_COLOR_TEXT,clNone,44);
    RoundRect(G,Side(Hero,From,Y+S(82),Max(S(4),Round(Line*Done)),S(4)),S(2),DP_COLOR_ACCENT,clNone);
  end;
end;

procedure TIPTVStudioSurface.DrawHome(G: TGPGraphics);
var Hero,R: TRect; Selected: Boolean;
begin
  CollectHome;
  Hero := HomeHeroRect;
  var Banner := FHomeBanner;
  for var I := 0 to 2 do
  begin
    if Banner.IsEmpty then Break;
    R := BannerCard(I);
    DrawGlass(G,R,S(14),FHoverBanner=I);
    // Its sign once more, faint, whole and clear of every edge.
    if R.Width>=S(236) then
    begin
      var Ghost := Side(R,R.Width-S(18+44),(R.Height-S(44)) div 2,S(44),S(44));
      DrawUiGlyph(G,SectionGlyphs[I+1],Ghost.CenterPoint.X,Ghost.CenterPoint.Y,S(42),
        MakeGDIColor(DP_COLOR_TEXT,IfThen(FHoverBanner=I,44,24)));
    end;
    var Badge := Side(R,S(14),(R.Height-S(44)) div 2,S(44),S(44));
    RoundRect(G,Badge,S(12),DP_COLOR_ACCENT,clNone,IfThen(FHoverBanner=I,44,28));
    DrawUiGlyph(G,SectionGlyphs[I+1],Badge.CenterPoint.X,Badge.CenterPoint.Y,S(23),MakeGDIColor(DP_COLOR_ACCENT));
    var Words := Side(R,S(70),0,R.Width-S(78),R.Height);
    var Middle := R.CenterPoint.Y;
    if (FHomeCounts[I+1]>0) or ShelfComing or (FHost.FStalkerPortal<>'') then
    begin
      TextAt(Translate(RailNames[I+1]),Rect(Words.Left,Middle-S(22),Words.Right,Middle+S(3)),11,DP_COLOR_TEXT,True);
      var Number: string := #$2026;
      if (FHomeCounts[I+1]=0) and ((FHost.FRequest<>nil) or FHost.FCachePreparing) then
      begin
        Bone(G,Side(Words,0,Words.Height div 2+S(7),S(46),S(9)),S(4));
        Number := '';
      end;
      if FHomeCounts[I+1]>0 then Number := FormatFloat('#,##0',FHomeCounts[I+1],TFormatSettings.Invariant);
      TextAt(Number,Rect(Words.Left,Middle+S(1),Words.Right,Middle+S(21)),9,DP_COLOR_MUTED);
    end
    else TextAt(Translate(RailNames[I+1]),Words,11,DP_COLOR_TEXT,True);
  end;
  if not FHomeShelf.IsEmpty then
  begin
    TextAt(Translate('Start with a channel'),Rect(FHomeShelf.Left,FHomeShelf.Top,FHomeShelf.Right,FHomeShelf.Top+S(26)),11,DP_COLOR_TEXT,True);
    for var I := 0 to High(FShelf) do
    begin
      R := ShelfCard(I);
      if R.IsEmpty then Break;
      if FShelf[I]>=FHost.FChannels.Count then Break;
      FShelfChannel := FHost.FChannels[FShelf[I]];
      try
        if (FShelfChannel.LogoUrl<>'') and ((FHost.FLogoCache=nil) or not FHost.FLogoCache.ContainsKey(FShelfChannel.LogoUrl)) then
          FHost.EnsureChannelLogoAsync(FShelfChannel.LogoUrl);
        var Drawn: Boolean;
        DrawCardCore(G,FBuffer.Canvas,I,R,Drawn);
      finally FShelfChannel := nil; end;
    end;
    if FShelf=nil then
      for var I := 0 to IfThen(FHost.FLiveKept>0,Min(FHost.FLiveKept,48),48)-1 do
      begin
        R := ShelfCard(I);
        if R.IsEmpty then Break;
        BoneCard(G,R,False,False);
      end;
  end
  else if (FShelf=nil) and FHomeTabs.IsEmpty and not Finding and (FHomeCounts[1]+FHomeCounts[2]+FHomeCounts[3]=0) then
  begin
    var Words := Translate('This source has no channels to show yet.');
    if (FHost.FRequest<>nil) or FHost.FCachePreparing or FHost.FIndexedCounting then Words := Translate('Loading...');
    TextAt(Words,Rect(Banner.Left,Banner.Bottom+S(40),Banner.Right,Banner.Bottom+S(80)),10,DP_COLOR_MUTED,False,True);
  end;
  if Assigned(FHost.FFeaturedChannel) and not Hero.IsEmpty then DrawContinue(G,Hero);
  var Coming := HomeComing;
  if Coming then
  begin
    DrawGlass(G,Hero,S(16),False);
    var Art := HomeHeroArtRect;
    Bone(G,Art,S(9));
    var From := S(14)+Art.Width+S(20);
    var Wide := Hero.Width-From-S(24+52+20);
    Bone(G,Side(Hero,From,S(30),Min(Wide,S(110)),S(9)),S(4));
    Bone(G,Side(Hero,From,S(52),Min(Wide*7 div 10,S(330)),S(15)),S(7));
    Bone(G,Side(Hero,From,S(82),Min(Wide div 2,S(200)),S(9)),S(4));
    Bone(G,Side(Hero,Hero.Width-S(24+52),(Hero.Height-S(52)) div 2,S(52),S(52)),S(26));
    if FHost.FFilteredChannels.Count=0 then
      for var I := 0 to HomeAmount-1 do
      begin
        R := CardRect(I,VisibleColumns);
        if (R.Bottom>FHomeGrid.Bottom) or FHomeGrid.IsEmpty then Break;
        BoneCard(G,R,Odd(FHost.FHomeShape+1),True);
      end;
  end;
  if FHomeTabs.IsEmpty then Exit;
  if (FHost.FFilteredChannels.Count=0) and not Coming and (FHomeGrid.Height>=S(70)) then
  begin
    // An empty list says what it is for.
    R := FHomeGrid;
    R.Bottom := Min(R.Bottom,R.Top+S(134));
    DrawGlass(G,R,S(14),False);
    var Mark := Side(R,S(18),(R.Height-S(48)) div 2,S(48),S(48));
    RoundRect(G,Mark,S(13),DP_COLOR_ACCENT,clNone,28);
    var Sign := ugHistory;
    var Title := Translate('No recently viewed channels');
    if FHost.FHomeFavoritesOnly then begin Sign := ugHeart; Title := Translate('No favorites yet'); end;
    DrawUiGlyph(G,Sign,Mark.CenterPoint.X,Mark.CenterPoint.Y,S(25),MakeGDIColor(DP_COLOR_ACCENT));
    var Line := Side(R,S(82),R.Height div 2-S(23),R.Width-S(100),S(24));
    if not FHost.FHomeFavoritesOnly then Line.Offset(0,S(11));
    TextAt(Title,Line,11,DP_COLOR_TEXT,True,False);
    Line.Offset(0,S(24));
    if FHost.FHomeFavoritesOnly then
      TextAt(Translate('Press the heart on any card to keep it here'),Line,9,DP_COLOR_MUTED,False,False);
  end;
  // Two buttons, each with its sign; the filled ground slides to the chosen one.
  FTabPill.Advance(GetTickCount64);
  var Near := HomeTabRect(False);
  var Far := HomeTabRect(True);
  for var Mode := 0 to 1 do
    RoundRect(G,HomeTabRect(Mode=1),S(17),MixColor(DP_COLOR_SURFACE,DP_COLOR_TEXT,IfThen(FHoverTab=Mode,9,4)/100));
  var At: Single := FTabPill.Value;
  R := Rect(Round(Near.Left+(Far.Left-Near.Left)*At),Near.Top,Round(Near.Right+(Far.Right-Near.Right)*At),Near.Bottom);
  RoundRect(G,R,S(17),SelectedFill(Ord(FHoverTab=Ord(FHost.FHomeFavoritesOnly))));
  for var Mode := 0 to 1 do
  begin
    R := HomeTabRect(Mode=1);
    Selected := (Mode=1)=FHost.FHomeFavoritesOnly;
    var Sign := Side(R,S(12),0,S(18),R.Height);
    var Glyph := ugHistory;
    if Mode=1 then Glyph := ugHeart;
    DrawUiGlyph(G,Glyph,Sign.CenterPoint.X,Sign.CenterPoint.Y,S(17),
      MakeGDIColor(IfThen(Selected,DP_COLOR_ACCENT,DP_COLOR_MUTED)));
    TextAt(HomeTabCaption(Mode=1),Side(R,S(36),0,R.Width-S(46),R.Height),9,
      IfThen(Selected or (FHoverTab=Mode),DP_COLOR_TEXT,DP_COLOR_MUTED),Selected,False);
  end;
end;

function TIPTVStudioSurface.InspectArtworkCard(Index: Integer;
  out Card, View: TRect; out FirstItem: Integer): Boolean;
begin
  FirstItem := FFirstItem;
  View := GridRect;
  Card := TRect.Empty;
  Result := FHost.FLibraryGrid.Visible and (Index >= FirstItem) and
    (Index < FHost.FFilteredChannels.Count);
  if Result and RowFlowEnabled then
  begin
    var W,H,Gap: Integer;
    var Strip: Double;
    var Full, Fragment: TRect;
    if View.Height<=0 then Exit(False);
    RowFlowMetrics(View,W,H,Gap,Strip);
    for var Row := 0 to (View.Height-1) div (H+Gap) do
      if RowFlowFragment(View,W,H,Gap,Row,Index-FirstItem,Strip,Full,Fragment) and
         (Fragment.Width*Fragment.Height > Card.Width*Card.Height) then
        Card := Fragment;
    Exit(not Card.IsEmpty);
  end;
  if Result then Card := AnimatedCardRect(Index);
end;
function TIPTVStudioSurface.ListRowRect(Index: Integer): TRect;
begin
  Result := GridRect;
  Inc(Result.Top,(Index-FFirstItem)*S(43));
  Result.Bottom := Result.Top+S(40);
end;

procedure TIPTVStudioSurface.DrawCatalog(G: TGPGraphics);
var
  M,View,Card,ButtonR: TRect;
  I,Index,Cols,Count,RowsToDraw,RowHeight: Integer;
  Heading: TRect;
  ClipState: GraphicsState;
  DCState: Integer;
begin
  M := MainRect;
  var Near := 0;
  var Name := Translate(RailNames[FHost.FSection]);
  if Finding then Name := Translate('Search results');
  FBuffer.Canvas.Font.Name := PlayerUIFont;
  FBuffer.Canvas.Font.Size := 16;
  FBuffer.Canvas.Font.Style := [fsBold];
  var NameWidth := FBuffer.Canvas.TextWidth(Name)+S(6);
  Heading := Side(M,Near,HeaderTop-M.Top,Max(1,M.Width-Near-FHeadWidth),S(44));
  TextAt(Name,Side(M,Near,Heading.Top-M.Top,Min(NameWidth,Heading.Width),Heading.Height),16,DP_COLOR_TEXT,True);
  if ((FHost.FSection<>0) or Finding) and (FHost.FFilteredChannels.Count>0) then
  begin
    var Amount := FHost.lblChannelCount.Caption;
    if not HasGroups then Amount := FormatFloat('#,##0',FHost.FFilteredChannels.Count,TFormatSettings.Invariant);
    TextAt(Amount,Side(M,Near+NameWidth+S(8),Heading.Top-M.Top+S(4),
      Max(0,Heading.Width-NameWidth-S(8)),Heading.Height-S(4)),9,DP_COLOR_MUTED);
  end;
  if FHost.FSection=0 then DrawHome(G)
  else
  begin
  if HasGroups then
  begin
    ButtonR := ToggleRect;
    var Open := not FHost.FNavigationCollapsed;
    var Fill := ButtonFill(False,Ord(FHoverToggle),Ord(FPressedToggle));
    if Open then Fill := SelectedFill(Ord(FHoverToggle));
    RoundRect(G,ButtonR,S(10),Fill);
    var Ink := IfThen(Open,DP_COLOR_ACCENT,DP_COLOR_MUTED);
    if not RoomyTools then
      DrawUiGlyph(G,ugMenu,ButtonR.CenterPoint.X,ButtonR.CenterPoint.Y,S(17),MakeGDIColor(Ink))
    else
    begin
      var Place := Side(ButtonR,S(10),0,S(18),ButtonR.Height);
      DrawUiGlyph(G,ugMenu,Place.CenterPoint.X,Place.CenterPoint.Y,S(17),MakeGDIColor(Ink));
      TextAt(Translate('Categories'),Side(ButtonR,S(34),0,ButtonR.Width-S(38),ButtonR.Height),9,DP_COLOR_TEXT);
    end;
  end;
  ButtonR := ViewToggleRect;
  RoundRect(G,ButtonR,S(10),DP_COLOR_ELEVATED);
  var Used := FilterRect(1).Right-M.Left;
  if PlayerIsArabic then Used := M.Right-FilterRect(1).Left;
  DrawPageLoadStatus(G,Side(M,Used+S(10),ButtonR.Top-M.Top,Max(1,M.Width-Used-S(20)-ButtonR.Width),ButtonR.Height));
  for var Mode := 0 to 1 do
  begin
    var Segment := ButtonR;
    InflateRect(Segment,-S(3),-S(3));
    var Half := (Segment.Left+Segment.Right) div 2;
    if (Mode=0)<>PlayerIsArabic then Segment.Right := Half else Segment.Left := Half;
    var Glyph := pgGrid2x2;
    if Mode=1 then Glyph := pgListVideo;
    var Ink := DP_COLOR_MUTED;
    if (Mode=0)=FHost.FLibraryGrid.Visible then
    begin
      RoundRect(G,Segment,S(7),SelectedFill);
      Ink := DP_COLOR_ACCENT;
    end
    else if FHoverView then Ink := DP_COLOR_TEXT;
    DrawPremiumGlyph(G,Glyph,(Segment.Left+Segment.Right)/2,
      (Segment.Top+Segment.Bottom)/2,S(17),MakeGDIColor(Ink));
  end;
  DrawFilter(G,0);
  DrawFilter(G,1);
  end;
  View := GridRect;
  DCState := SaveDC(FBuffer.Canvas.Handle);
  ClipState := G.Save;
  try
    IntersectClipRect(FBuffer.Canvas.Handle,View.Left,View.Top,
      View.Right,View.Bottom);
    FClipPath.Reset;
    FClipPath.AddRectangle(MakeRect(View.Left,View.Top,View.Width,View.Height));
    G.SetClip(FClipPath,CombineModeIntersect);
  Count := FHost.FFilteredChannels.Count;
  if GridComing then DrawBoneGrid(G,View)
  else if (not FHost.FLibraryGrid.Visible) and (FHost.FSection<>0) then
  begin
    for Index := FFirstItem to Min(Count-1,FFirstItem+View.Height div S(43)) do
    begin
      ButtonR := ListRowRect(Index);
      if ButtonR.Bottom>View.Bottom then Break;
      RoundRect(G,ButtonR,S(7),IfThen(Index=FHost.lstChannels.ItemIndex,SelectedFill(Ord(Index=FHoverCard)),
        MixColor(DP_COLOR_ELEVATED,DP_COLOR_TEXT,0.07*Ord(Index=FHoverCard))));
      var Channel := FHost.FFilteredChannels[Index];
      if (Channel=FHost.FIndexedPlaceholder) and (Channel.Name=Translate('Loading...')) then
      begin
        Bone(G,Side(ButtonR,S(44),S(6),S(36),S(28)),S(6));
        Bone(G,Side(ButtonR,S(92),S(15),ButtonR.Width*(26+(Index*7) mod 15) div 100,S(10)),S(5));
        Continue;
      end;
      var LabelR := Rect(ButtonR.Left+S(14),ButtonR.Top,ButtonR.Right-S(14),ButtonR.Bottom);
      var LogoR := Rect(LabelR.Left+S(30),ButtonR.Top+S(6),LabelR.Left+S(66),ButtonR.Bottom-S(6));
      var NumberR := Rect(LabelR.Left,ButtonR.Top,LogoR.Left-S(4),ButtonR.Bottom);
      if PlayerIsArabic then
      begin
        LogoR := Rect(LabelR.Right-S(66),LogoR.Top,LabelR.Right-S(30),LogoR.Bottom);
        NumberR := Rect(LogoR.Right+S(4),ButtonR.Top,LabelR.Right,ButtonR.Bottom);
        LabelR.Right := LogoR.Left-S(10);
      end
      else LabelR.Left := LogoR.Right+S(10);
      TextAt(IntToStr(Index+1),NumberR,8,DP_COLOR_MUTED,False,True);
      RoundRect(G,LogoR,S(6),DP_COLOR_BG);
      var Logo: TGPImage := nil;
      if (Channel.LogoUrl<>'') and Assigned(FHost.FLogoCache) and
         FHost.FLogoCache.TryGetValue(Channel.LogoUrl,Logo) and
         Assigned(Logo) and (Logo.GetWidth>0) and (Logo.GetHeight>0) then
      begin
        InflateRect(LogoR,-S(3),-S(3));
        var Scale := Min(LogoR.Width/Logo.GetWidth,LogoR.Height/Logo.GetHeight);
        var W := Logo.GetWidth*Scale;
        var H := Logo.GetHeight*Scale;
        G.DrawImage(Logo,LogoR.CenterPoint.X-W/2,LogoR.CenterPoint.Y-H/2,W,H);
      end
      else
        DrawPremiumGlyph(G,pgTV,LogoR.CenterPoint.X,LogoR.CenterPoint.Y,
          S(15),MakeGDIColor(DP_COLOR_MUTED));
      if FHost.FSection=1 then
      begin
        var Tag := Channel.QualityLabel;
        if Tag<>'' then
        begin
          var Badge := Rect(LabelR.Right-S(42),ButtonR.Top+S(8),LabelR.Right,ButtonR.Bottom-S(8));
          if PlayerIsArabic then
          begin
            Badge := Rect(LabelR.Left,Badge.Top,LabelR.Left+S(42),Badge.Bottom);
            LabelR.Left := Badge.Right+S(8);
          end
          else LabelR.Right := Badge.Left-S(8);
          RoundRect(G,Badge,S(10),DP_COLOR_BG);
          TextAt(Tag,Badge,8,DP_COLOR_MUTED,True,True);
        end;
      end;
      TextAt(Channel.Name,LabelR,9,DP_COLOR_TEXT,Index=FHost.lstChannels.ItemIndex);
    end;
  end
  else if RowFlowEnabled then
    DrawRowFlow(G,View)
  else
  begin
    Cols := VisibleColumns;
    // Include BOTH old and new visible rows during an active topology move.
    // Otherwise the newly wrapped row can pop into existence midway.
    RowHeight := CardRect(FFirstItem,Cols).Height+S(14);
    if FReflow.Active and (FReflowFromColumns<>FColumns) then
    begin
      Cols := Max(Cols,FReflowFromColumns);
      RowHeight := Min(RowHeight,
        CardRect(FFirstItem,FReflowFromColumns).Height+S(14));
    end;
    RowsToDraw := Max(2,View.Height div Max(1,RowHeight)+3);
    for I := FFirstItem to Min(Count-1,FFirstItem+RowsToDraw*Cols+Cols) do
    begin
      Card := AnimatedCardRect(I);
      if (FHost.FSection=0) and (Card.Bottom>View.Bottom) then Break;
      if (Card.Bottom <= View.Top) or (Card.Top >= View.Bottom) or
         (Card.Right <= View.Left) or (Card.Left >= View.Right) then Continue;
      DrawCard(G,I,Card);
      if FA19Enabled and FA19Motion.Logging then
        FA19Motion.RecordDraw(I,A19Identity(I),Card,View,CurrentPPI,
          VisibleColumns,Round(FNav.Value),FLastPaintMs);
    end;
  end;

  // No full-viewport veil. Fading to almost black at the layout midpoint
  // was the visible 12/13-frame flash captured in the A08 screenshots.
  finally
    G.Restore(ClipState);
    RestoreDC(FBuffer.Canvas.Handle,DCState);
  end;
  FRetryRect := Rect(0,0,0,0);
  if (Count=0) and ((FHost.FSection<>0) or Finding) and not GridComing then
  begin
    // Why there is nothing here, in the middle of the free space.
    var Words := Translate('Nothing here');
    if FHost.edtSearch.Text<>'' then Words := Translate('No matching titles')
    else if FHost.FSection=4 then Words := Translate('Press the heart on any card to keep it here');
    var Middle := View.CenterPoint;
    var PageState := spsIdle;
    var PageKey := FHost.ActiveStalkerPageKey;
    var Silent := (FHost.FSection in [2,3]) and (FHost.FStalkerPortal<>'') and (PageKey<>'') and
      FHost.FStalkerPageStates.TryGetValue(PageKey,PageState) and (PageState<>spsReady);
    Silent := Silent and (PageState=spsFailed);
    if Silent then Words := Translate('The portal is not answering right now. It usually returns within a few minutes.');
    var Disc := Bounds(Middle.X-S(36),Middle.Y-S(64),S(72),S(72));
    RoundRect(G,Disc,S(36),DP_COLOR_ELEVATED);
    var Picture := SectionGlyphs[FHost.FSection];
    if FHost.edtSearch.Text<>'' then Picture := ugSearch;
    DrawUiGlyph(G,Picture,Disc.CenterPoint.X,Disc.CenterPoint.Y,S(32),MakeGDIColor(DP_COLOR_MUTED));
    TextAt(Words,Rect(View.Left,Disc.Bottom+S(10),View.Right,Disc.Bottom+S(38)),10,DP_COLOR_MUTED,False,True);
    if Silent then
    begin
      FRetryRect := Bounds(Middle.X-S(70),Disc.Bottom+S(50),S(140),S(34));
      RoundRect(G,FRetryRect,S(9),DP_COLOR_ELEVATED);
      TextAt(Translate('Retry'),FRetryRect,10,DP_COLOR_TEXT,False,True);
    end;
  end;
  DrawScroll(G,False);
  DrawDetails(G);
end;

procedure TIPTVStudioSurface.Render;
var
  G: TGPGraphics;
  Stopwatch: TStopwatch;
  Main: TRect;
  DCState: Integer;
  Trace: Boolean;
  AfterGeometry, AfterSidebar, AfterCatalog: Double;
begin
  if FStopping or (ClientWidth < 1) or (ClientHeight < 1) then Exit;
  Stopwatch := TStopwatch.StartNew;
  if FCardRasterEnabled then Inc(FCardRasterFrame);
  Trace := FA19Enabled and FA19Motion.Logging;
  AfterGeometry:=0;
  AfterSidebar:=0;
  AfterCatalog:=0;
  if FA19Enabled then
  begin
    FA19Motion.BeginFrame;
    if FA19Motion.Active then A19UpdateVisualRects;
  end;
  if Trace then AfterGeometry:=Stopwatch.Elapsed.TotalMilliseconds;
  if (FSeriesPane = nil) or not FSeriesPane.Visible then FHost.PrimeSurface;
  EnsureBuffer;
  if FPosterLight <> PlayerLightTheme then
  begin
    FPosterCache.Clear;
    ClearCardRasters;
    FPosterLight := PlayerLightTheme;
  end;
  Color := DP_COLOR_SURFACE;
  FBuffer.Canvas.Brush.Color := Color;
  FBuffer.Canvas.FillRect(Rect(0,0,ClientWidth,ClientHeight));
  G := TGPGraphics.Create(FBuffer.Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    DrawSidebar(G);
  finally
    G.Free;
  end;
  if Trace then AfterSidebar:=Stopwatch.Elapsed.TotalMilliseconds;
  // Clip the entire content in one pass, including GDI text and GDI+ media.
  Main := MainRect;
  DCState := SaveDC(FBuffer.Canvas.Handle);
  try
    IntersectClipRect(FBuffer.Canvas.Handle,Main.Left,Main.Top,
      Main.Right,Main.Bottom);
    G := TGPGraphics.Create(FBuffer.Canvas.Handle);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      if (FSeriesPane = nil) or not FSeriesPane.Visible then DrawCatalog(G);
    finally
      G.Free;
    end;
  finally
    RestoreDC(FBuffer.Canvas.Handle,DCState);
  end;
  if Trace then AfterCatalog:=Stopwatch.Elapsed.TotalMilliseconds;
  BitBlt(Canvas.Handle,0,0,ClientWidth,ClientHeight,
    FBuffer.Canvas.Handle,0,0,SRCCOPY);
  FBufferWhole := True;
  Stopwatch.Stop;
  FLastPaintMs := Stopwatch.Elapsed.TotalMilliseconds;
  if FHost.FFilteredChannels.Virtual and Assigned(FHost.FMeasureLog) then
    FHost.MeasureEvent('catalog_frame','catalog'+#9,Round(FLastPaintMs*1000),
      FHost.FIndexedPages.Count,FHost.FArtworkWorkers,'paint-microseconds');
  if Trace then FA19Motion.EndFrame(FLastPaintMs,AfterGeometry,
    AfterSidebar-AfterGeometry,AfterCatalog-AfterSidebar,FLastPaintMs-AfterCatalog);
end;

procedure TIPTVStudioSurface.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := Params.Style or WS_CLIPCHILDREN;
end;
procedure TIPTVStudioSurface.Paint;
begin
  var Part := Canvas.ClipRect;
  var Rail := RailRect;
  if FBufferWhole and not Part.IsEmpty and (Part.Left>=Rail.Left) and (Part.Right<=Rail.Right) then RenderRail
  else Render;
end;

// The mark travels between two sections: the cards beside it are not touched.
procedure TIPTVStudioSurface.RenderRail;
begin
  var Rail := RailRect;
  var DC := FBuffer.Canvas.Handle;
  var State := SaveDC(DC);
  try
    IntersectClipRect(DC,Rail.Left,0,Rail.Right,ClientHeight);
    FBuffer.Canvas.Brush.Color := DP_COLOR_SURFACE;
    FBuffer.Canvas.FillRect(Rect(Rail.Left,0,Rail.Right,ClientHeight));
    var G := TGPGraphics.Create(FBuffer.Canvas.Handle);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      DrawSidebar(G,True);
    finally G.Free; end;
  finally RestoreDC(DC,State); end;
  BitBlt(Canvas.Handle,Rail.Left,0,Rail.Width,ClientHeight,FBuffer.Canvas.Handle,Rail.Left,0,SRCCOPY);
end;

procedure TIPTVStudioSurface.WmEraseBkgnd(var M: TWMEraseBkgnd);
begin
  M.Result := 1;
end;

procedure TIPTVStudioSurface.Resize;
begin
  inherited;
  // Debounce only physical WM_SIZE storms. Sidebar tween topology is
  // evaluated directly in ClockTick; cards are interpolated on one canvas.
  FColumnCommitDue := GetTickCount64 + 95;
  FClock.Enabled := True;
  if not FLayoutReady and (ClientWidth>S(450)) then
  begin
    FColumnCommitDue := 0;
    CommitColumns;
  end;
  PositionInputs;
  Invalidate;
end;

procedure TIPTVStudioSurface.CommitColumns;
var
  Desired, GridWidth, StableGridWidth, NavWidth, TargetW, Gap,
    MinW, MaxW, MaxCols: Integer;
  Threshold: Double;
  Tick: UInt64;
begin
  if FA19Enabled then
  begin
    CommitColumnsA19;
    Exit;
  end;
  GridWidth := Max(1, GridRect.Width);
  if TilesShown then
  begin
    // Home: fixed 192 px cards from the content edge; as many columns as the
    // real width fits, so collapsing the rail pulls the next cards up.
    Desired := VisibleColumns;
    if FLayoutReady and (Desired=FColumns) then Exit;
    FColumns := Desired;
    FReflowFromColumns := Desired;
    FReflow.Reset(1);
    FLayoutReady := True;
    Invalidate;
    Exit;
  end;
  // A16: topology calculated from the expanded-sidebar endpoint.
  StableGridWidth := GridWidth; // no groups here: the side keeps its width
  // Prefer a comfortable width before adding a new column, rather
  // than immediately shrinking cards and expanding them again.
  TargetW := Max(1,S(212));
  Gap := Max(1,S(14));
  MinW := Max(1,S(148));
  MaxW := Max(1,S(238));
  // Aim for approximately 212 logical pixels per poster. Distribute all
  // remaining width into the card widths, not blank right-hand gutters.
  MaxCols := EnsureRange((StableGridWidth+Gap) div (MinW+Gap),1,20);
  Desired := EnsureRange((StableGridWidth+Gap+(TargetW+Gap) div 2) div
    (TargetW+Gap),1,MaxCols);
  while (Desired<MaxCols) and
    ((StableGridWidth-(Desired-1)*Gap) div Desired>MaxW) do Inc(Desired);
  // 18px hysteresis on the column boundary avoids 4/5/4 oscillations
  // when a resize ends near the threshold.
  if FLayoutReady and (Abs(Desired-FColumns)=1) then
  begin
    Threshold := (Min(Desired,FColumns)+0.5)*(TargetW+Gap)-Gap;
    if Abs(StableGridWidth-Threshold)<S(18) then Desired := FColumns;
  end;
  if not FLayoutReady then
  begin
    FColumns := Desired;
    FReflowFromColumns := Desired;
    FReflow.Reset(1);
    FLayoutReady := True;
    Invalidate;
    Exit;
  end;
  if Desired=FColumns then Exit;
  if FReflow.Active then
  begin
    FColumnCommitDue := GetTickCount64+100;
    Exit;
  end;
  if not FHost.FLibraryGrid.Visible then
  begin
    // List mode has no grid topology to animate.
    FColumns := Desired;
    FReflowFromColumns := Desired;
    Invalidate;
    Exit;
  end;
  // Switch to the next intact grid as soon as its width threshold is met.
  // The rail and viewport continue animating on the existing A10 clock.
  FColumns := Desired;
  FReflowFromColumns := Desired;
  FReflow.Reset(1);
  Invalidate;
end;

function TIPTVStudioSurface.A20DesiredColumns: Integer;
var
  Width, Gap, TargetW, MinW, MaxW, MaxCols: Integer;
  Boundary: Integer;
begin
  // One deterministic policy used for both rendering and Windows QA.
  // The real measured viewport width, NOT a virtual expanded-sidebar width,
  // determines the final topology after each physical resize.
  Width := Max(1, GridRect.Width);
  Gap := S(14);
  MinW := S(160);
  MaxW := S(206);
  TargetW := S(185);
  // Home keeps the fixed 192 px card and simply fits as many as the width
  // allows, so collapsing the rail adds cards instead of leaving a gap.
  if TilesShown then Exit(VisibleColumns);
  // A19 routes are validated for 2<->3, 3<->4 and 4<->5 only. Never
  // advertise six columns then leave five forever because 5<->6 has no
  // safe reservation plan. Additional topologies require new vetted routes.
  MaxCols := EnsureRange((Width+Gap) div (MinW+Gap),1,5);
  Result := EnsureRange((Width+Gap) div (TargetW+Gap),1,MaxCols);
  while (Result < MaxCols) and
    ((Width-(Result-1)*Gap) div Result > MaxW+S(14)) do Inc(Result);
  // Hysteresis is applied only inside a narrow +/-10 logical-pixel band.
  // When a window is much narrower, the old topology is never preserved.
  if FLayoutReady and (Abs(Result-FColumns)=1) then
  begin
    Boundary := Max(Result,FColumns)*(TargetW+Gap)-Gap;
    if Abs(Width-Boundary)<S(10) then Result := FColumns;
  end;
end;

function TIPTVStudioSurface.A20CurrentColumns: Integer;
begin
  Result := FColumns;
end;

function TIPTVStudioSurface.A20ExpectedColumns: Integer;
begin
  Result := A20DesiredColumns;
end;

function TIPTVStudioSurface.A20NavigationWidth: Integer;
begin
  Result := Round(FNav.Value);
end;

function TIPTVStudioSurface.A20NavigationCollapsed: Boolean;
begin
  Result := FHost.FNavigationCollapsed;
end;

function TIPTVStudioSurface.A20MotionIdle: Boolean;
begin
  Result := not FNav.Active and not FReflow.Active and
    not FA19Motion.Active and (FColumnCommitDue = 0);
end;

procedure TIPTVStudioSurface.CommitColumnsA19;
var
  View: TRect;
  Desired, Width, Gap, MinW: Integer;
  Required, OldRows, NewRows, OldH, NewH, Total, I, Prior: Integer;
  Tick: UInt64;
  Starts: TA19RectArray;
  Finals, OldFinals: TA19RectArray;
  Identities: array[0..A19_MAX_CARDS-1] of string;
  PreviewOk: Boolean;
begin
  View := GridRect;
  Width := Max(1,View.Width);
  Gap := S(14);
  // Final cards retain the premium 160-206px logical range whenever the
  // screen can fit it. During shrink, old five-column cells must be allowed
  // to be temporarily narrower until a 5->4->3 route makes more room.
  // A19 rejected 844px viewports because it required 1072px, leaving five
  // columns forever even though the user had returned to the 1243px window.
  MinW := S(112); // transitional safety, not target card size
  Desired := A20DesiredColumns;
  if not FLayoutReady then
  begin
    FColumns := Desired;
    FReflowFromColumns := Desired;
    FReflow.Reset(1);
    FLayoutReady := True;
    Invalidate;
    Exit;
  end;
  Tick := GetTickCount64;
  if FA19Motion.Active then
  begin
    // A19 quick reversal uses the SAME recorded safe route backwards,
    // starting at its actual interpolated progress (no new old CardRect).
    // Respect the FULL requested direction, even if a fast physical resize
    // has skipped over the preceding topology. A19 compared only exact old
    // and new column counts and unnecessarily finished 4->5 when the user
    // had already shrunk the window down to a three-column target.
    if (not FA19Reverse) and
      (((FA19Motion.NewColumns>FA19Motion.OldColumns) and
        (Desired<=FA19Motion.OldColumns)) or
       ((FA19Motion.NewColumns<FA19Motion.OldColumns) and
        (Desired>=FA19Motion.OldColumns))) then
    begin
      FA19Reverse := True;
      if FA19Motion.UniformTiming then A21Retarget(0,Tick,FA19DurationMs)
      else FReflow.MoveTo(0,Tick,Max(120,Round(FA19DurationMs*FReflow.Value)));
    end
    else if FA19Reverse and
      (((FA19Motion.NewColumns>FA19Motion.OldColumns) and
        (Desired>=FA19Motion.NewColumns)) or
       ((FA19Motion.NewColumns<FA19Motion.OldColumns) and
        (Desired<=FA19Motion.NewColumns))) then
    begin
      FA19Reverse := False;
      if FA19Motion.UniformTiming then A21Retarget(1,Tick,FA19DurationMs)
      else FReflow.MoveTo(1,Tick,Max(120,Round(FA19DurationMs*(1-FReflow.Value))));
    end;
    // A request for a third topology is reevaluated immediately after
    // finishing/reversing this reserved, non-colliding route.
    Exit;
  end;
  if Desired=FColumns then Exit;
  if TilesShown then
  begin
    // Home cards are fixed-size and anchored to the content edge; a new
    // column only pulls the next card up, so commit it directly.
    FColumns := Desired;
    FReflowFromColumns := Desired;
    Invalidate;
    Exit;
  end;
  // A genuine 3->5 resize crosses two safe adjacent topologies.
  // Plan 3->4, then 4->5, never jump over the intermediate grid.
  if Desired > FColumns+1 then Desired := FColumns+1
  else if Desired < FColumns-1 then Desired := FColumns-1;
  if not FHost.FLibraryGrid.Visible then
  begin
    FColumns := Desired;
    FReflowFromColumns := Desired;
    Invalidate;
    Exit;
  end;
  // Precomputed paths cover adjacent column changes and at most 18 nearby
  // real cards. On large/unsupported viewports, retain safe A16 topology
  // with 206px capped cards, NEVER unsafe diagonal FLIP or opacity holes.
  if Abs(Desired-FColumns) <> 1 then Exit;
  OldH := CardRect(FFirstItem,FColumns).Height+Gap;
  NewH := CardRect(FFirstItem,Desired).Height+Gap;
  // Include exactly the partially visible last row in both grids.
  // Adding an entirely invisible guard row here incorrectly disabled all
  // 4<->5 paths on typical 720p monitors (20 > A19_MAX_CARDS).
  OldRows := Max(1,(View.Height+Max(1,OldH)-1) div Max(1,OldH));
  NewRows := Max(1,(View.Height+Max(1,NewH)-1) div Max(1,NewH));
  Required := Max(FColumns*OldRows,Desired*NewRows);
  Total := Max(0,FHost.FFilteredChannels.Count-FFirstItem);
  Required := Min(Required,Total);
  if (Required < 2) or (Required > A19_MAX_CARDS) then Exit;
  // Guarantee that every reserved lane will still fit at the smallest
  // grid width reached by this sidebar gesture. Unsupported small windows
  // retain A16's non-stretched cards instead of freezing half-way.
  var ExpandedSafeWidth := Min(Width,
    Width - (S(NavWide)-S(Round(FNav.Value))));
  // Real temporary SLOT capacity, rather than the premium final card width.
  // At 125% DPI A19's minimum 160 logical px required 1072 physical px for
  // five columns; the real 1243px-window viewport was only 844px. The
  // canonical route can actually use 154px physical cells and safely reflow
  // into 4 then 3 columns. Only prevent impossibly tiny transit cells.
  if ExpandedSafeWidth < Max(Desired,FColumns)*MinW +
      (Max(Desired,FColumns)-1)*Gap then
  begin
    FColumnCommitDue := Tick + 120; // retry after WM_SIZE/rail settles
    Exit;
  end;
  for I := 0 to Required-1 do
  begin
    Starts[I] := CardRect(FFirstItem+I,FColumns);
    OffsetRect(Starts[I],-View.Left,-View.Top);
    Identities[I] := A19Identity(FFirstItem+I);
  end;
  if not FA19Motion.Prepare(Starts,Identities,FColumns,Desired,
    FFirstItem,Required) then Exit;
  Prior := FColumns;
  FReflowFromColumns := FColumns;
  FColumns := Desired;
  for I := 0 to Required-1 do
  begin
    OldFinals[I] := CardRect(FFirstItem+I,Prior);
    Finals[I] := CardRect(FFirstItem+I,Desired);
  end;
  // Require an actual safe initial visual snapshot before accepting route.
  PreviewOk := FA19Motion.Update(0,View,CurrentPPI,FHost.FSection,
    PlayerIsArabic,OldFinals,Finals);
  if not PreviewOk then
  begin
    FColumns := Prior;
    FReflowFromColumns := Prior;
    FA19Motion.Cancel;
    Exit;
  end;
  FA19Reverse := False;
  FA19DurationMs := EnsureRange(FA19Motion.WaveCount*26+125,340,700);
  if FA19Motion.UniformTiming then
  begin
    // Keep bounded total time, but preserve time for longer travel.
    FA19DurationMs := EnsureRange(Round(FA19Motion.TotalDistance*29+105),300,700);
    FA21Start := 0;
    FA21Target := 1;
  end;
  FReflow.Reset(0);
  FReflow.MoveTo(1,Tick,FA19DurationMs);
  FClock.Enabled := True;
  Invalidate;
end;

procedure TIPTVStudioSurface.PositionInputs;
var
  Cat: TRect;
  Editing: Boolean;
begin
  if FStopping or not Assigned(FHost.FSort) then Exit;
  // Native drop-down controls remain as DATA models only. The owner-drawn
  // surface renders both fields on EVERY frame, including rest and movement.
  // Styled PlayerMenu handles clicks; no VCL field changes parent/position
  // or switches paint ownership at the beginning/end of a tween.
  if FHost.FSort.Visible then FHost.FSort.Visible := False;
  if FHost.FQuality.Visible then FHost.FQuality.Visible := False;
  if Assigned(FSeriesPane) and FSeriesPane.Visible then
  begin
    var Bounds := MainRect;
    if FSeriesPane.BoundsRect <> Bounds then
    begin
      FSeriesPane.SetBounds(Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height);
    end;
  end;
  PlaceTools;
  Cat := CategoryRect;
  Editing := Visible and FCategoryEdit.Focused and
    (FNav.Value>NavWide-2) and (Cat.Height>S(43)) and
    not FHost.FCategoriesCollapsed;
  if FCategoryEdit.Visible <> Editing then FCategoryEdit.Visible := Editing;
  if Editing then
    PlaceGroupEdit;
end;

procedure TIPTVStudioSurface.PlaceGroupEdit;
begin
  FCategoryEdit.BoundsRect := Side(CategoryRect,S(12+34),S(10+8),CategoryRect.Width-S(22+42),S(21));
end;

// The search and the buttons stand at the far edge: they keep their place
// while the side opens and closes.
procedure TIPTVStudioSurface.PlaceTools;
var Far: Integer;

  procedure Put(Control: TControl; Top, W, H: Integer);
  begin
    var Host := MainRect;
    Inc(Far,W);
    var R := Side(Host,Host.Width-Far,Top,W,H);
    if Control.BoundsRect<>R then Control.BoundsRect := R;
    Inc(Far,S(8));
  end;

begin
  var Pane := Assigned(FSeriesPane) and FSeriesPane.Visible;
  Far := 0;
  var Top := HeaderTop-MainRect.Top+S(5);
  Put(FHost.FMoreButton,Top,S(38),S(36));
  Put(FHost.FTopSearchCard,Top,EnsureRange(ClientWidth div 4,S(180),Min(S(320),Max(S(180),MainRect.Width div 2))),S(36));
  FHeadWidth := Far;
  FHost.PlaceSearchField;
  for var Control in TArray<TControl>.Create(FHost.FMoreButton,FHost.FTopSearchCard) do
    if Control.Visible=Pane then Control.Visible := not Pane;
  var Details := DetailsRect;
  Far := S(12);
  Top := Details.Top-MainRect.Top+(S(76)-S(36)) div 2;
  FHost.btnWatch.IconOnly := False;
  Put(FHost.btnWatch,Top,Max(S(104),FHost.btnWatch.NeededWidth),S(36));
  for var Button in TArray<TPlayerTextButton>.Create(FHost.btnFav,FHost.btnEPG,FHost.btnRecordStream,FHost.btnCopyUrl,FHost.btnCheckHealth) do
  begin
    Button.IconOnly := True;
    Put(Button,Top,S(38),S(36));
  end;
  FActionsWidth := Far;
  for var Button in TArray<TControl>.Create(FHost.btnWatch,FHost.btnFav,FHost.btnEPG,FHost.btnRecordStream,FHost.btnCopyUrl,FHost.btnCheckHealth) do
    if Button.Visible<>(DetailsShown and not Pane) then Button.Visible := DetailsShown and not Pane;
end;

procedure TIPTVStudioSurface.ClockTick(Sender: TObject);
var
  Tick: UInt64;
  Animating: Boolean;
begin
  if FStopping then Exit;
  Tick := GetTickCount64;
  // What moves beside the mark on the rail? Without any of it only the rail is drawn.
  var Wide := FNav.Active or FTabPill.Active or FAccordion.Active or FReflow.Active or
    FFilterArrow[0].Active or FFilterArrow[1].Active or (FColumnCommitDue<>0) or FA19Motion.Active or not FPill.Active;
  var Rail := RailRect;
  FNav.Advance(NavClock);
  if not FNav.Active then FClock.Interval := IfThen(FPill.Active,10,16);
  for var I := 0 to High(FFilterArrow) do FFilterArrow[I].Advance(Tick);
  FAccordion.Advance(Tick);
  FPill.Advance(Tick);
  FTabPill.Advance(Tick);
  FReflow.Advance(Tick);
  if FA19Enabled then
  begin
    if FA19Motion.Active and (not FReflow.Active) then
    begin
      if FA19Reverse then FColumns := FA19Motion.OldColumns
      else FColumns := FA19Motion.NewColumns;
      FReflowFromColumns := FColumns;
      FA19Motion.Cancel;
      // A22: keep samples in memory until Stop; no disk I/O between reflows.
      if FA19PendingScroll <> 0 then
      begin
        FFirstItem := EnsureRange(FFirstItem+FA19PendingScroll,0,MaxFirstItem);
        if (FA19PendingScroll>0) and (FFirstItem+VisibleColumns >= MaxFirstItem) then
          FHost.RequestSelectedStalkerPage(True);
        FA19PendingScroll := 0;
      end;
    end;
    if (FColumnCommitDue=0) or (Tick>=FColumnCommitDue) then
    begin
      FColumnCommitDue := 0;
      CommitColumnsA19;
    end;
    PositionInputs;
    Animating := FNav.Active or FPill.Active or FTabPill.Active or FAccordion.Active or FReflow.Active or
    FFilterArrow[0].Active or FFilterArrow[1].Active or
      (FColumnCommitDue<>0) or FA19Motion.Active;
    if not Animating then FClock.Enabled := False;
    if Wide or FReflow.Active or FA19Motion.Active then Invalidate else InvalidateRect(Handle,@Rail,False);
    Exit;
  end;
  // FColumns and the scroll anchor were committed atomically. No midpoint
  // mutation of the visible item map is allowed while Paint is running.
  if not FReflow.Active then
  begin
    // Follow sidebar width AS IT CHANGES. Waiting for FNav.Active=False
    // leaves a large empty gap and then jumps to the new column count.
    if (FColumnCommitDue=0) or (Tick>=FColumnCommitDue) then
    begin
      FColumnCommitDue := 0;
      CommitColumns;
    end;
    if not FReflow.Active then FReflowFromColumns := FColumns;
  end;
  // Only the focused category text editor is a live child HWND;
  // sorting/rating are drawn by the same canvas on every frame.
  PositionInputs;
  Animating := FNav.Active or FPill.Active or FTabPill.Active or FAccordion.Active or FReflow.Active or
    FFilterArrow[0].Active or FFilterArrow[1].Active or
    (FColumnCommitDue<>0);
  if not Animating then FClock.Enabled := False;
  if Wide or FReflow.Active then Invalidate else InvalidateRect(Handle,@Rail,False);
end;

procedure TIPTVStudioSurface.ToggleSidebar;
begin
  if FStopping or not HasGroups then Exit;
  if FHost.FChannelFlyout.Visible then FHost.CloseChannelFlyout(nil);
  if PlayerMenuShows(FSortMenu) or PlayerMenuShows(FQualityMenu) then ClosePlayerMenus;
  var Before := Ord(FHost.FNavigationCollapsed);
  var Flowing := RowFlowEnabled and ((FSeriesPane=nil) or not FSeriesPane.Visible);
  // Turned back halfway, the same pictures serve again.
  if Flowing and (not FNav.Active or (FMorph=nil) or (FMorph.Count=0)) then PrepareMorph(Before);
  FHost.FNavigationCollapsed := not FHost.FNavigationCollapsed;
  if Flowing and (FMorph<>nil) and (FMorph.Count>0) then
  begin
    FFirstItem := FMorphStart[1-Before];
    FRowOffset := FMorphOffset[1-Before];
    FRowOffsetItem := FFirstItem;
  end;
  FNavSlides := True;
  SettleNav;
  FNavSlides := False;
  PositionInputs;
  FClock.Enabled := True;
  Invalidate;
end;

procedure TIPTVStudioSurface.SyncAccordion;
begin
  FHomeStale := True;
  SettleNav;
  PositionInputs;
end;

procedure TIPTVStudioSurface.CloseSeriesPane;
begin
  if FSeriesPane = nil then Exit;
  FHost.FBoneOwner := nil;
  FBackTool := -1;
  if FPageTool>=0 then
  begin
    // The page may be in the middle of a key or a press of its own.
    var Page := FSeriesPane;
    FSeriesPane := nil;
    FPageTool := -1;
    Inc(FHost.FPageSerial);
    if Page.ContainsControl(Screen.ActiveControl) and CanFocus then SetFocus;
    Page.Hide;
    RemoveComponent(Page);
    TThread.ForceQueue(nil,TThreadProcedure(procedure begin Page.Free; end));
    SettleNav;
  end
  else
  begin
    FSeriesPane.Hide;
    FreeAndNil(FSeriesPane);
  end;
  PositionInputs;
  Invalidate;
end;
procedure TIPTVStudioSurface.SectionChanged;
begin
  if FMorph<>nil then FMorph.Clear;
  ClearCardRasters;
  if FA19Enabled then
  begin
    FA19Motion.Cancel;
    FReflow.Reset(1);
  end;
  if FPageTool<0 then CloseSeriesPane; // a page of the rail holds nothing of the catalog
  FFirstItem := 0;
  FCategoryScroll := 0;
  SyncAccordion;
  FHoverCard := -1;
  Invalidate;
end;

procedure TIPTVStudioSurface.CatalogChanged(ResetScroll: Boolean);
begin
  if FStopping then Exit;
  if FMorph<>nil then FMorph.Clear;
  // Stalker can append a second catalog page while the user resizes.
  // Keep the animation when the first N Provider IDs are unchanged;
  // A19UpdateVisualRects checks the actual identities on the next paint.
  if ResetScroll and FA19Enabled and FA19Motion.Active then
  begin
    FA19Motion.Cancel;
    FReflow.Reset(1);
  end;
  if ResetScroll then
  begin
    ClearCardRasters;
    {$IFDEF QA_HOOK}QAWheelLog := QAWheelLog + Format(' reset@%d', [FFirstItem]);{$ENDIF}
    FFirstItem := 0;
  end;
  FFirstItem := EnsureRange(FFirstItem,0,Max(0,FHost.FFilteredChannels.Count-1));
  SyncAccordion; // places the tools as well
  Invalidate;
end;

procedure TIPTVStudioSurface.CategoryChanged(Sender: TObject);
begin
  if FStopping or not Assigned(FHost.FCategorySearch) then Exit;
  if FHost.FCategorySearch.Text <> FCategoryEdit.Text then
    FHost.FCategorySearch.Text := FCategoryEdit.Text;
  FCategoryScroll := 0;
  CatalogChanged;
end;

procedure TIPTVStudioSurface.CategoryInputExit(Sender: TObject);
begin
  if FStopping then Exit;
  FCategoryEdit.Visible := False;
  Invalidate;
end;

procedure TIPTVStudioSurface.FilterMenuClick(Sender: TObject);
var
  Code, Idx: Integer;
  Target: TPlayerDropList;
begin
  if FStopping then Exit;
  Code := TMenuItem(Sender).Tag;
  Idx := Code mod 1000;
  if Code >= 1000 then Target := FHost.FQuality
  else Target := FHost.FSort;
  if (Idx<0) or (Idx>=Target.Items.Count) then Exit;
  if Target.ItemIndex<>Idx then
  begin
    Target.ItemIndex := Idx;
    FHost.ChangeLibraryFilters(Target);
    Invalidate;
  end;
end;

procedure TIPTVStudioSurface.FilterMenuClosed(Sender: TObject);
begin
  if FStopping then Exit;
  for var I := 0 to High(FFilterArrow) do
    FFilterArrow[I].MoveTo(0,GetTickCount64,160);
  FClock.Enabled := True;
end;

procedure TIPTVStudioSurface.DrawFilter(G: TGPGraphics; Index: Integer);
var R,LabelR: TRect; Target: TPlayerDropList; X,CY: Integer;
    State: GraphicsState; Fill: TColor;
begin
  Target := FHost.FSort;
  if Index=1 then Target := FHost.FQuality;
  if Target=nil then Exit;
  R := FilterRect(Index);
  Fill := DP_COLOR_ELEVATED;
  if (FHoverFilter=Index) or (FFilterArrow[Index].Value>0) then Fill := ButtonFill(False,1,0);
  RoundRect(G,R,S(10),Fill);
  // What it does, quiet, then what is chosen.
  var Near := S(12);
  if RoomyTools then
  begin
    TextAt(FilterName(Index),Side(R,Near,0,WordWidth(FilterName(Index)),R.Height),9,DP_COLOR_MUTED);
    Inc(Near,WordWidth(FilterName(Index))+S(6));
  end;
  LabelR := Side(R,Near,0,R.Width-Near-S(24),R.Height);
  TextAt(FilterValue(Index),LabelR,9,DP_COLOR_TEXT);
  X := R.Right-S(15);
  if PlayerIsArabic then X := R.Left+S(15);
  CY := (R.Top+R.Bottom) div 2;
  State := G.Save;
  try
    G.TranslateTransform(X,CY);
    G.RotateTransform(FFilterArrow[Index].Value);
    DrawPremiumGlyph(G,pgChevronDown,0,0,S(16),MakeGDIColor(DP_COLOR_MUTED));
  finally
    G.Restore(State);
  end;
end;

procedure TIPTVStudioSurface.OpenFilterMenu(Kind: Integer;
  const Bounds: TRect);
var
  Root, Row: TMenuItem;
  Target: TPlayerDropList;
  I: Integer;
begin
  if FStopping or FNav.Active then Exit;
  if Kind=0 then
  begin
    Root := FSortMenu;
    Target := FHost.FSort;
  end
  else
  begin
    Root := FQualityMenu;
    Target := FHost.FQuality;
  end;
  if PlayerMenuShows(Root) then
  begin
    ClosePlayerMenus;
    Exit;
  end;
  Root.Clear;
  Root.Tag := NativeInt(Handle);
  for I:=0 to Target.Items.Count-1 do
  begin
    Row := TMenuItem.Create(Root);
    Row.Caption := StringReplace(Translate(Target.Items[I]),'&','&&',[rfReplaceAll]);
    Row.Tag := Kind*1000+I;
    Row.RadioItem := True;
    Row.Checked := I=Target.ItemIndex;
    Row.OnClick := FilterMenuClick;
    Root.Add(Row);
  end;
  var AnchorX := Bounds.Left;
  if PlayerIsArabic then AnchorX := Bounds.Right;
  var ScreenBounds := TRect.Create(ClientToScreen(Bounds.TopLeft),ClientToScreen(Bounds.BottomRight));
  ShowPlayerMenu(FHost,Root,ClientToScreen(Point(AnchorX,
    Bounds.Bottom+S(4))),Bounds.Width,FilterMenuClosed,PlayerIsArabic,@ScreenBounds);
  if PlayerMenuShows(Root) then
  begin
    FFilterArrow[Kind].MoveTo(180,GetTickCount64,160);
    FClock.Enabled := True;
    Invalidate;
  end;
end;

function TIPTVStudioSurface.OnDisc(const Card: TRect; const P: TPoint): Boolean;
begin
  var Middle := Point(Card.CenterPoint.X,(Card.Top+S(6)+Card.Bottom-CS(36,Card.Width)) div 2);
  Result := Hypot(P.X-Middle.X,P.Y-Middle.Y)<=S(23);
end;

function TIPTVStudioSurface.CardAt(X,Y: Integer; out Index: Integer;
  out Heart: Boolean): Boolean;
var
  I,Count: Integer;
  R: TRect;
begin
  Result := False;
  Index := -1;
  Heart := False;
  FHitPlay := False;
  var View := GridRect;
  if not PtInRect(View,Point(X,Y)) then Exit;
  if not FHost.FLibraryGrid.Visible and (FHost.FSection<>0) then
  begin
    var Delta := Y-View.Top;
    Index := FFirstItem+Delta div S(43);
    var Row := ListRowRect(Index);
    Exit((Row.Bottom<=View.Bottom) and PtInRect(Row,Point(X,Y)) and
      (Index<FHost.FFilteredChannels.Count));
  end;
  if RowFlowEnabled then
  begin
    var W,H,Gap: Integer;
    var Strip: Double;
    var Fragment: TRect;
    RowFlowMetrics(View,W,H,Gap,Strip);
    var Row := (Y-View.Top+RowOffset) div RowFlowRowPitch;
    var First := Max(0,Floor(Row*Strip/(W+Gap))-1);
    var Last := Min(FHost.FFilteredChannels.Count-FFirstItem-1,
      Ceil(((Row+1)*Strip-Gap)/(W+Gap)));
    for I := First to Last do
      if RowFlowFragment(View,W,H,Gap,Row,I,Strip,R,Fragment) and
         PtInRect(Fragment,Point(X,Y)) then
      begin
        Index := FFirstItem+I;
        Heart := PtInRect(CardActionRect(R,True),Point(X,Y));
        FHitPlay := OnDisc(R,Point(X,Y));
        Exit(True);
      end;
    Exit;
  end;
  // Card positions are temporarily transitioning, so ignore clicks until
  // the new hit map is stable. Prevent selecting an invisible old card.
  if FReflow.Active and not FA19Enabled then Exit;
  Count := FHost.FFilteredChannels.Count;
  for I := FFirstItem to Min(Count-1,FFirstItem+Max(60,VisibleColumns*6)) do
  begin
    R := AnimatedCardRect(I);
    if (FHost.FSection=0) and (R.Bottom>View.Bottom) then Break;
    if not PtInRect(R,Point(X,Y)) then Continue;
    Index := I;
    Heart := PtInRect(CardActionRect(R,True),Point(X,Y));
    FHitPlay := OnDisc(R,Point(X,Y));
    Result := True;
    Exit;
  end;
end;

procedure TIPTVStudioSurface.MouseDown(Button: TMouseButton;
  Shift: TShiftState; X,Y: Integer);
var
  I,Index,CatI: Integer;
  Heart: Boolean;
  R,Cat: TRect;
begin
  inherited;
  if Button<>mbLeft then Exit;
  if PtInRect(FRetryRect,Point(X,Y)) then begin FHost.ReloadStalkerPage; Invalidate; Exit; end;
  if OnToggle(X,Y) then
  begin
    FPressedToggle := True;
    MouseCapture := True;
    Invalidate;
    Exit;
  end;
  if PtInRect(ProfileRect,Point(X,Y)) then
  begin
    FHost.btnSwitchServerClick(nil);
    Exit;
  end;
  for I := 1 to 3 do
    if PtInRect(SectionArrowRect(I),Point(X,Y)) then
    begin
      if not FNav.Active then
      begin
        FPressedArrow := I;
        MouseCapture := True;
        Invalidate;
      end;
      Exit;
    end;
  for I := 0 to 4 do
  begin
    if PtInRect(NavRect(I),Point(X,Y)) then
    begin
      FHost.ChangeLibrarySectionCore(FHost.FLibrarySections[I]);
      SectionChanged;
      Exit;
    end;
  end;
  var Tool := ToolAt(Point(X,Y));
  if Tool>=0 then
  begin
    FHoverTool := -1;
    FHost.RunLibraryAction(RailTools[Tool].Code);
    Exit;
  end;
  Cat := CategoryRect;
  if (FNav.Value>NavWide-2) and PtInRect(Side(Cat,S(12),S(10),Cat.Width-S(22),S(36)),Point(X,Y)) then
  begin
    FCategoryEdit.Visible := True;
    PlaceGroupEdit;
    if FCategoryEdit.CanFocus then FCategoryEdit.SetFocus
    else FCategoryEdit.Visible := False;
    Invalidate;
    Exit;
  end;
  for I := 0 to 1 do
  begin
    R := ScrollThumbRect(I=1);
    if R.IsEmpty then Continue;
    InflateRect(R,S(4),0);
    if PtInRect(R,Point(X,Y)) then
    begin
      FDragThumb := I+1;
      FThumbGrabY := Y-R.Top;
      Exit;
    end;
  end;
  if PtInRect(CategoryRows,Point(X,Y)) then
  begin
    CatI := EnsureRange(FCategoryScroll,0,CategoryLimit)+(Y-CategoryRows.Top) div S(GroupPitch);
    if (CatI>=0) and (CatI<FHost.FVisibleCategories.Items.Count) then
    begin
      FHost.FVisibleCategories.ItemIndex := CatI;
      FHost.ChooseVisibleCategory(nil);
      CatalogChanged(True);
    end;
    Exit;
  end;
  R := MainRect;
  var SortR := FilterRect(0);
  var QualityR := FilterRect(1);
  if (FHost.FSection<>0) and PtInRect(SortR,Point(X,Y)) then
  begin
    OpenFilterMenu(0,SortR);
    Exit;
  end;
  if (FHost.FSection<>0) and PtInRect(QualityR,Point(X,Y)) then
  begin
    OpenFilterMenu(1,QualityR);
    Exit;
  end;
  R := MainRect;
  if (FHost.FSection<>0) and PtInRect(ViewToggleRect,Point(X,Y)) then
  begin
    var WantGrid := (X<ViewToggleRect.CenterPoint.X)<>PlayerIsArabic;
    if WantGrid=FHost.FLibraryGrid.Visible then Exit;
    FHost.ToggleLibraryView(nil);
    FHost.ScheduleArtwork;
    FFirstItem := Min(FFirstItem,MaxFirstItem);
    FHoverCard := -1;
    CatalogChanged;
    Exit;
  end;
  if FHost.FSection=0 then
  begin
    R := HomeContinueRect;
    if PtInRect(R,Point(X,Y)) and Assigned(FHost.FFeaturedChannel) and not Finding then
    begin
      FHost.PlayFeatured(nil);
      Exit;
    end;
    for I := 0 to 2 do
      if PtInRect(BannerCard(I),Point(X,Y)) then
      begin
        FHost.ChangeLibrarySectionCore(FHost.FLibrarySections[I+1]);
        SectionChanged;
        Exit;
      end;
    I := ShelfAt(Point(X,Y));
    if (I>=0) and (FShelf[I]<FHost.FChannels.Count) then
    begin
      FHost.PlayChannel(FHost.FChannels[FShelf[I]]);
      Exit;
    end;
    R := HomeTabRect(False);
    if PtInRect(R,Point(X,Y)) then
    begin
      FHost.ChangeHomeShelf(FHost.FRecentTab);
      CatalogChanged(True);
      SlideTab(0);
      Exit;
    end;
    R := HomeTabRect(True);
    if PtInRect(R,Point(X,Y)) then
    begin
      FHost.ChangeHomeShelf(FHost.FFavoriteTab);
      CatalogChanged(True);
      SlideTab(1);
      Exit;
    end;
  end;
  if CardAt(X,Y,Index,Heart) then
  begin
    FHost.lstChannels.ItemIndex := Index;
    FHost.UpdateChannelInfoPanel;
    var PlayNow := (FHitPlay or (FHost.FSection=0)) and not Heart;
    if Heart then FHost.btnFavClick(nil);
    PositionInputs;
    if PlayNow then FHost.btnWatchClick(nil);
    Invalidate;
  end;
end;

procedure TIPTVStudioSurface.DblClick;
var Index: Integer; Heart: Boolean; P: TPoint;
begin
  inherited;
  // Only a double-click ON a card plays it. A double-click on the rail
  // (e.g. "Movies / VOD"), filters or empty space used to play whatever
  // title happened to be selected.
  P := ScreenToClient(Mouse.CursorPos);
  if not CardAt(P.X, P.Y, Index, Heart) or Heart or FHitPlay then Exit;
  if (FHost.lstChannels.ItemIndex >= 0) and
     (FHost.lstChannels.ItemIndex < FHost.FFilteredChannels.Count) then
    FHost.lstChannelsDblClick(nil);
end;

procedure TIPTVStudioSurface.MouseUp(Button: TMouseButton;
  Shift: TShiftState; X,Y: Integer);
begin
  if Button=mbLeft then
  begin
    // A thumb released at the end of the list asks for the next page: a
    // request made during the drag may have been coalesced with one still
    // loading, and only a wheel tick asked again (seen in QA).
    if FDragThumb=1 then
    begin
      var AtEnd := FFirstItem+VisibleColumns>=MaxFirstItem;
      if RowFlowEnabled then AtEnd := AtEnd or (RowFlowScrollPos>=RowFlowScrollMax);
      if AtEnd then FHost.RequestSelectedStalkerPage(True);
    end;
    FDragThumb := 0;
    if FPressedToggle then
    begin
      FPressedToggle := False;
      MouseCapture := False;
      if OnToggle(X,Y) then
      begin
        FToggleSpot := Point(X,Y);
        FToggleTick := GetTickCount64;
        ToggleSidebar;
      end;
    end;
    var Arrow := FPressedArrow;
    FPressedArrow := -1;
    if Arrow>=0 then
    begin
      MouseCapture := False;
      if not FNav.Active and PtInRect(SectionArrowRect(Arrow),Point(X,Y)) then
        FHost.ToggleChannelFlyout(FHost.FSectionArrows[Arrow]);
    end;
    Invalidate;
  end;
  inherited;
end;

procedure TIPTVStudioSurface.MouseMove(Shift: TShiftState; X,Y: Integer);
var
  I,H,Index: Integer;
  Heart: Boolean;
  Cat: TRect;
begin
  inherited;
  if FDragThumb<>0 then
  begin
    var Track := ScrollTrackRect(FDragThumb=2);
    var Thumb := ScrollThumbRect(FDragThumb=2);
    var Travel := Max(1,Track.Height-Thumb.Height);
    var ScrollFraction := EnsureRange(Y-FThumbGrabY-Track.Top,0,Travel);
    if FDragThumb=2 then FCategoryScroll := MulDiv(ScrollFraction,CategoryLimit,Travel)
    else if RowFlowEnabled then
    begin
      SetRowFlowScrollPos(MulDiv(ScrollFraction,RowFlowScrollMax,Travel));
      if (FFirstItem+VisibleColumns>=MaxFirstItem) or (RowFlowScrollPos>=RowFlowScrollMax) then
        FHost.RequestSelectedStalkerPage(True);
    end
    else
    begin
      FFirstItem := MulDiv(ScrollFraction,MaxFirstItem,Travel);
      if FHost.FLibraryGrid.Visible and (ScrollFraction<Travel) then
        FFirstItem := (FFirstItem div VisibleColumns)*VisibleColumns;
      if FFirstItem+VisibleColumns>=MaxFirstItem then FHost.RequestSelectedStalkerPage(True);
    end;
    Invalidate;
    Exit;
  end;
  H := -1;
  var OverToggle := PtInRect(ToggleRect,Point(X,Y));
  if FHoverToggle <> OverToggle then
  begin
    FHoverToggle := OverToggle;
    Invalidate;
  end;
  var Spot := Point(X,Y);
  var OverContinue := (FHost.FSection=0) and not Finding and Assigned(FHost.FFeaturedChannel) and
    PtInRect(HomeContinueRect,Spot);
  if OverContinue <> FHoverContinue then
  begin
    FHoverContinue := OverContinue;
    Invalidate;
  end;
  var Shelf := ShelfAt(Spot);
  var OnBanner := -1;
  var OnTab := -1;
  if (FHost.FSection=0) and not FHomeTabs.IsEmpty then
    for I := 0 to 1 do if PtInRect(HomeTabRect(I=1),Spot) then OnTab := I;
  if OnTab<>FHoverTab then
  begin
    FHoverTab := OnTab;
    Invalidate;
  end;
  if FHost.FSection=0 then for I := 0 to 2 do if PtInRect(BannerCard(I),Spot) then OnBanner := I;
  if (Shelf<>FHoverShelf) or (OnBanner<>FHoverBanner) then
  begin
    FHoverShelf := Shelf;
    FHoverBanner := OnBanner;
    Invalidate;
  end;
  var OverView := (FHost.FSection<>0) and PtInRect(ViewToggleRect,Spot);
  var OverProfile := PtInRect(ProfileRect,Spot);
  var Filter := -1;
  if FHost.FSection<>0 then
    for I := 0 to 1 do if PtInRect(FilterRect(I),Spot) then Filter := I;
  var Arrow := -1;
  for I := 1 to 3 do if PtInRect(SectionArrowRect(I),Spot) then Arrow := I;
  if (OverView<>FHoverView) or (OverProfile<>FHoverProfile) or
     (Filter<>FHoverFilter) or (Arrow<>FHoverArrow) then
  begin
    FHoverView := OverView;
    FHoverProfile := OverProfile;
    FHoverFilter := Filter;
    FHoverArrow := Arrow;
    Invalidate;
  end;
  for I := 0 to 4 do if PtInRect(NavRect(I),Spot) then H := I;
  var OnTool := ToolAt(Spot);
  if (FHoverNav<>H) or (FHoverTool<>OnTool) then
  begin
    FHoverTool := OnTool;
    FHoverNav := H;
    Invalidate;
  end;
  H := -1;
  if CardAt(X,Y,Index,Heart) then H := Index;
  if (FHoverCard<>H) or (FHoverHeart<>Heart) or (FHoverPlay<>FHitPlay) then
  begin
    FHoverPlay := FHitPlay;
    FHoverCard := H;
    FHoverHeart := Heart;
    Invalidate;
  end;
  Cat := CategoryRows;
  H := -1;
  if PtInRect(Cat,Spot) then
    H := EnsureRange(FCategoryScroll,0,CategoryLimit)+(Y-Cat.Top) div S(GroupPitch);
  if OverView or OverProfile or (Filter>=0) or (Arrow>=0) or Heart or FHitPlay or ((FHoverCard>=0) and (FHost.FSection=0)) or OverContinue or OverToggle or
    (FHoverNav>=0) or (OnTool>=0) or (FHoverShelf>=0) or (FHoverBanner>=0) or (FHoverTab>=0) then Cursor := crHandPoint
  else Cursor := crDefault;
  if FHoverCategory<>H then
  begin
    FHoverCategory := H;
    Invalidate;
  end;
end;

// Everything that is not a card, a row or a button moves the window.
procedure TIPTVStudioSurface.CMDragSpot(var Msg: TMessage);
var Index: Integer; Heart: Boolean;
begin
  var P := Point(SmallInt(LoWord(Msg.LParam)),SmallInt(HiWord(Msg.LParam)));
  if PtInRect(ToggleRect,P) or PtInRect(ProfileRect,P) or (ShelfAt(P)>=0) or (ToolAt(P)>=0) then Exit;
  for var I := 0 to 4 do if PtInRect(NavRect(I),P) then Exit;
  for var I := 0 to 1 do
  begin
    var Bar := ScrollTrackRect(I=1);
    InflateRect(Bar,S(6),0);
    if not ScrollThumbRect(I=1).IsEmpty and PtInRect(Bar,P) then Exit;
  end;
  if FHost.FSection=0 then
  begin
    for var I := 0 to 2 do if PtInRect(BannerCard(I),P) then Exit;
    if PtInRect(HomeTabRect(False),P) or PtInRect(HomeTabRect(True),P) or
      not FHomeHero.IsEmpty and PtInRect(HomeContinueRect,P) then Exit;
  end
  else if PtInRect(FilterRect(0),P) or PtInRect(FilterRect(1),P) or PtInRect(ViewToggleRect,P) then Exit;
  if (FNav.Value>NavSmall+1) and (PtInRect(CategoryRows,P) or
    PtInRect(Side(CategoryRect,S(12),S(10),CategoryRect.Width-S(22),S(36)),P)) then Exit;
  if CardAt(P.X,P.Y,Index,Heart) then Exit;
  Msg.Result := 1;
end;

procedure TIPTVStudioSurface.CmMouseLeave(var M: TMessage);
begin
  inherited;
  FHoverToggle := False;
  FHoverContinue := False;
  FHoverTab := -1;
  FHoverView := False;
  FHoverProfile := False;
  FHoverHeart := False;
  FHoverFilter := -1;
  FHoverArrow := -1;
  Cursor := crDefault;
  FHoverTool := -1;
  FHoverNav := -1;
  FHoverCard := -1;
  FHoverCategory := -1;
  FHoverShelf := -1;
  FHoverBanner := -1;
  FHoverPlay := False;
  Invalidate;
end;

function TIPTVStudioSurface.DoMouseWheel(Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint): Boolean;
var
  P: TPoint;
  Step: Integer;
begin
  P := ScreenToClient(MousePos);
  Step := Max(1,Abs(WheelDelta) div WHEEL_DELTA);
  if PtInRect(SideRect,P) then
  begin
    if WheelDelta<0 then Inc(FCategoryScroll,Step)
    else Dec(FCategoryScroll,Step);
    FCategoryScroll := EnsureRange(FCategoryScroll,0,CategoryLimit);
  end
  else
  begin
    if (ssCtrl in Shift) and RowFlowEnabled then
    begin
      FHost.SetCardsInRow(EnsureRange(VisibleColumns-Sign(WheelDelta),2,10));
      Exit(True);
    end;
    var RowStep := VisibleColumns;
    if not FHost.FLibraryGrid.Visible then RowStep := EnsureRange(Mouse.WheelScrollLines,1,10);
    if FA19Enabled and FA19Motion.Active then
    begin
      // Repositioning FFirstItem mid-route would instantly rebind all slots.
      // Preserve the user's wheel intent and apply it at the settled boundary.
      if WheelDelta<0 then Inc(FA19PendingScroll,Step*RowStep)
      else Dec(FA19PendingScroll,Step*RowStep);
      Result := True;
      Exit;
    end;
    if RowFlowEnabled then
    begin
      // Wheel moves the grid by whole rows from where it is, keeping any
      // pixel offset from a drag (no snap back to a row boundary).
      var Delta := Step*RowFlowRowPitch;
      if WheelDelta<0 then SetRowFlowScrollPos(RowFlowScrollPos+Delta)
      else SetRowFlowScrollPos(RowFlowScrollPos-Delta);
    end
    else
    begin
      if WheelDelta<0 then Inc(FFirstItem,Step*RowStep)
      else Dec(FFirstItem,Step*RowStep);
      FFirstItem := EnsureRange(FFirstItem,0,MaxFirstItem);
    end;
    {$IFDEF QA_HOOK}QAWheelLog := QAWheelLog + Format(' w%d:%d/%d', [WheelDelta, FFirstItem, MaxFirstItem]);{$ENDIF}
    if (WheelDelta < 0) and (FFirstItem + VisibleColumns >= MaxFirstItem) then
      FHost.RequestSelectedStalkerPage(True);
  end;
  if not FHost.FLibraryGrid.Visible then FHost.ScheduleArtwork;
  Invalidate;
  Result := True;
end;

procedure TIPTVStudioSurface.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if FA19Enabled and FA19Motion.Active and (Key in [VK_UP,VK_DOWN]) then
  begin
    if Key=VK_DOWN then Inc(FA19PendingScroll,VisibleColumns)
    else Dec(FA19PendingScroll,VisibleColumns);
    Key := 0;
    Exit;
  end;
  if Key=VK_RETURN then
  begin
    FHost.btnWatchClick(nil);
    Key := 0;
  end
  else if Key=VK_DOWN then
  begin
    FFirstItem := Min(Max(0,FHost.FFilteredChannels.Count-1),
      FFirstItem+VisibleColumns);
    if FFirstItem + VisibleColumns >= MaxFirstItem then FHost.RequestSelectedStalkerPage(True);
    Invalidate;
    Key := 0;
  end
  else if Key=VK_UP then
  begin
    FFirstItem := Max(0,FFirstItem-VisibleColumns);
    Invalidate;
    Key := 0;
  end
  else if Key=VK_SPACE then
  begin
    ToggleSidebar;
    Key := 0;
  end;
end;

procedure TIPTVStudioSurface.RefreshInputBounds;
begin
  PositionInputs;
  Invalidate;
end;


procedure TIPTVLibraryGrid.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := (Params.Style and not (WS_VSCROLL or WS_HSCROLL)) or
    WS_CLIPCHILDREN or WS_CLIPSIBLINGS;
end;

procedure TIPTVLibraryGrid.WndProc(var Message: TMessage);
begin
  // Never reuse pixels belonging to the OLD grid rectangle while its parent
  // is moving. SWP_NOCOPYBITS prevents ghost images from copied child pixels.
  if (Message.Msg = WM_WINDOWPOSCHANGING) and (Message.LParam <> 0) then
  begin
    var P := PWindowPos(Message.LParam);
    if (P^.flags and (SWP_NOSIZE or SWP_NOMOVE)) <> (SWP_NOSIZE or SWP_NOMOVE) then
      P^.flags := P^.flags or SWP_NOCOPYBITS;
  end;
  if Message.Msg = WM_ERASEBKGND then
  begin
    // The previous implementation acknowledged the erase without painting it.
    // The newly exposed area then retained stale columns and duplicated cards.
    if Message.WParam <> 0 then
    begin
      var Background := CreateSolidBrush(ColorToRGB(DP_COLOR_SURFACE));
      try
        var Bounds := Rect(0, 0, ClientWidth, ClientHeight);
        Winapi.Windows.FillRect(HDC(Message.WParam), Bounds, Background);
      finally
        DeleteObject(Background);
      end;
    end;
    Message.Result := 1;
    Exit;
  end;
  if (Message.Msg = WM_MOUSEWHEEL) and (RowCount > 0) then
  begin
    if Owner is TFrmIPTV then TFrmIPTV(Owner).FLastCatalogInteraction := GetTickCount64;
    Inc(FWheelDelta, SmallInt(HiWord(Message.WParam)));
    var Steps := FWheelDelta div WHEEL_DELTA;
    FWheelDelta := FWheelDelta mod WHEEL_DELTA;
    if Steps <> 0 then
    begin
      var VisRows := Max(1, ClientHeight div Max(1, DefaultRowHeight));
      TopRow := EnsureRange(TopRow - Steps, 0, Max(0, RowCount - VisRows));
      if Assigned(OnTopLeftChanged) then OnTopLeftChanged(Self);
      UpdateWindow(Handle);
    end;
    Message.Result := 0;
    Exit;
  end;
  inherited;
end;

constructor TIPTVScrollBar.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque, csCaptureMouse];
  DoubleBuffered := True;
  ParentDoubleBuffered := False;
  FDragTimer := TTimer.Create(Self);
  FDragTimer.Enabled := False;
  FDragTimer.Interval := 16;
  FDragTimer.OnTimer := FlushDrag;
end;

procedure TIPTVScrollBar.FlushDrag(Sender: TObject);
begin
  FDragTimer.Enabled := False;
  if Assigned(FOnScroll) then FOnScroll(Self);
end;

procedure TIPTVScrollBar.UpdateRows(TopRow, VisibleRows, TotalRows: Integer);
begin
  if (FTopRow = TopRow) and (FVisibleRows = VisibleRows) and (FTotalRows = TotalRows) then Exit;
  if not FDragging then FTopRow := TopRow;
  FVisibleRows := VisibleRows;
  FTotalRows := TotalRows;
  Invalidate;
end;

function TIPTVScrollBar.ThumbRect: TRect;
begin
  var Pad := MulDiv(4, CurrentPPI, 96);
  var Span := Max(0, ClientHeight - 2 * Pad);
  var Limit := FTotalRows - FVisibleRows;
  if (Limit <= 0) or (Span = 0) then Exit(TRect.Empty);
  var ThumbHeight := Min(Span, Max(MulDiv(26, CurrentPPI, 96),
    MulDiv(Span, FVisibleRows, FTotalRows)));
  var Y := Pad + MulDiv(EnsureRange(FTopRow, 0, Limit), Span - ThumbHeight, Limit);
  Result := Rect(Pad, Y, ClientWidth - Pad, Y + ThumbHeight);
end;

procedure TIPTVScrollBar.Paint;
begin
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  if FRailTrack then Canvas.Brush.Color := DP_COLOR_BG;
  if FUseParentCardColor and (Parent is TModernCardPanel) then
    Canvas.Brush.Color := TModernCardPanel(Parent).CardColor;
  Canvas.FillRect(ClientRect);
  var Thumb := ThumbRect;
  if Thumb.IsEmpty then Exit;
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    var Track := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), MulDiv(2, CurrentPPI, 96));
    try
      var Pad := MulDiv(4, CurrentPPI, 96);
      G.DrawLine(Track, ClientWidth / 2, Single(Pad), ClientWidth / 2, ClientHeight - Pad);
    finally
      Track.Free;
    end;
    var ThumbColor := DP_COLOR_SCROLL;
    if FDragging then ThumbColor := DP_COLOR_TEXT
    else if MouseInClient then ThumbColor := DP_COLOR_MUTED;
    var Pen := TGPPen.Create(MakeGDIColor(ThumbColor), Thumb.Width);
    try
      Pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
      G.DrawLine(Pen, ClientWidth / 2, Thumb.Top + Thumb.Width / 2,
        ClientWidth / 2, Thumb.Bottom - Thumb.Width / 2);
    finally
      Pen.Free;
    end;
  finally
    G.Free;
  end;
end;

procedure TIPTVScrollBar.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  var Thumb := ThumbRect;
  if Thumb.IsEmpty then Exit;
  if (Y >= Thumb.Top) and (Y < Thumb.Bottom) then
  begin
    FGrabOffset := Y - Thumb.Top;
    FDragging := True;
    Invalidate;
  end
  else
  begin
    if Y < Thumb.Top then Dec(FTopRow, FVisibleRows)
    else Inc(FTopRow, FVisibleRows);
    FTopRow := EnsureRange(FTopRow, 0, FTotalRows - FVisibleRows);
    if Assigned(FOnScroll) then FOnScroll(Self);
    Invalidate;
  end;
end;

procedure TIPTVScrollBar.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if not FDragging or not (ssLeft in Shift) then Exit;
  var Pad := MulDiv(4, CurrentPPI, 96);
  var Travel := ClientHeight - 2 * Pad - ThumbRect.Height;
  if Travel <= 0 then Exit;
  var Row := MulDiv(EnsureRange(Y - FGrabOffset - Pad, 0, Travel), FTotalRows - FVisibleRows, Travel);
  if Row = FTopRow then Exit;
  FTopRow := Row;
  Invalidate;
  Update;
  var NowTick := GetTickCount64;
  if NowTick - FLastDragTick >= 16 then
  begin
    FLastDragTick := NowTick;
    FDragTimer.Enabled := False;
    if Assigned(FOnScroll) then FOnScroll(Self);
  end
  else if not FDragTimer.Enabled then
    FDragTimer.Enabled := True;
end;

procedure TIPTVScrollBar.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and FDragging then
  begin
    MouseMove([ssLeft], X, Y);
    if FDragTimer.Enabled then FlushDrag(nil);
    FDragging := False;
    Invalidate;
  end;
  inherited;
end;

procedure TIPTVScrollBar.CaptureChanged(var Msg: TMessage);
begin
  inherited;
  if not FDragging then Exit;
  if FDragTimer.Enabled then FlushDrag(nil);
  FDragging := False;
  Invalidate;
  if Parent <> nil then Parent.Invalidate;
end;

procedure TIPTVScrollBar.CMMouseEnter(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TIPTVScrollBar.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TIPTVListBox.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := (Params.Style and not (WS_VSCROLL or WS_BORDER)) or WS_CLIPCHILDREN;
  Params.ExStyle := Params.ExStyle and not WS_EX_CLIENTEDGE;
end;

destructor TIPTVListBox.Destroy;
begin
  FreeAndNil(FRowBuffer);
  inherited;
end;

procedure TIPTVListBox.InstallScroll(UseParentCardColor: Boolean);
begin
  FScroll := TIPTVScrollBar.Create(Self);
  if Parent <> nil then FScroll.Parent := Parent else FScroll.Parent := Self;
  FScroll.FUseParentCardColor := UseParentCardColor;
  FScroll.FOnScroll := ScrollChanged;
  UpdateScroll;
end;

procedure TIPTVListBox.UpdateScroll;
begin
  if FUpdatingScroll or (FScroll = nil) or not HandleAllocated or
     (csDestroying in ComponentState) then Exit;
  FUpdatingScroll := True;
  try
    if (GetWindowLong(Handle, GWL_STYLE) and WS_VSCROLL) <> 0 then ShowScrollBar(Handle, SB_VERT, False);
    var Rows := Max(1, ClientHeight div Max(1, ItemHeight));
    var Limit := Max(0, Count - Rows);
    var BarWidth := MulDiv(16, CurrentPPI, 96);
    var ShowBar := Visible and (Limit > 0);
    if (FScroll.Parent <> Self) and (Parent <> nil) then
    begin
      var BaseMargin := MulDiv(8, CurrentPPI, 96);
      if ShowBar then
      begin
        if PlayerIsArabic then
        begin
          if Margins.Left <> BaseMargin + BarWidth then Margins.Left := BaseMargin + BarWidth;
        end
        else
        begin
          if Margins.Right <> BaseMargin + BarWidth then Margins.Right := BaseMargin + BarWidth;
        end;
      end
      else
      begin
        if Margins.Left <> BaseMargin then Margins.Left := BaseMargin;
        if Margins.Right <> BaseMargin then Margins.Right := BaseMargin;
      end;
      var BarX := BoundsRect.Right;
      if PlayerIsArabic then BarX := BoundsRect.Left - BarWidth;
      if (FScroll.Left <> BarX) or (FScroll.Top <> Top) or (FScroll.Width <> BarWidth) or (FScroll.Height <> Height) then
        FScroll.SetBounds(BarX, Top, BarWidth, Height);
    end
    else
    begin
      var BarX := ClientWidth - BarWidth;
      if PlayerIsArabic then BarX := 0;
      if (FScroll.Left <> BarX) or (FScroll.Top <> 0) or (FScroll.Width <> BarWidth) or (FScroll.Height <> ClientHeight) then
        FScroll.SetBounds(BarX, 0, BarWidth, ClientHeight);
    end;
    FScroll.UpdateRows(Max(0, TopIndex), Rows, Count);
    if FScroll.Visible <> ShowBar then
    begin
      FScroll.Visible := ShowBar;
      if ShowBar then FScroll.BringToFront;
    end;
  finally
    FUpdatingScroll := False;
  end;
end;

procedure TIPTVListBox.ScrollChanged(Sender: TObject);
begin
  if FUpdatingScroll then Exit;
  if Owner is TFrmIPTV then TFrmIPTV(Owner).FLastCatalogInteraction := GetTickCount64;
  if TopIndex <> FScroll.FTopRow then
  begin
    TopIndex := FScroll.FTopRow;
    UpdateWindow(Handle);
  end;
end;

procedure TIPTVListBox.ReserveScrollGutter(var Row: TRect);
begin
  if (FScroll = nil) or not FScroll.Visible or (FScroll.Parent <> Self) then Exit;
  if PlayerIsArabic then Inc(Row.Left, FScroll.Width)
  else Dec(Row.Right, FScroll.Width);
end;

procedure TIPTVListBox.WndProc(var Message: TMessage);
begin
  if FUseOwnBackground and (Message.Msg = WM_WINDOWPOSCHANGING) and (Message.LParam <> 0) then
  begin
    var Change := PWindowPos(Message.LParam);
    if (Change^.flags and SWP_NOSIZE) = 0 then
      Change^.flags := Change^.flags or SWP_NOCOPYBITS;
  end;
  if Message.Msg = WM_ERASEBKGND then
  begin
    // Owner draw only fills existing rows. Paint only the uncovered viewport below the last row.
    var ItemH := Max(1, ItemHeight);
    var VisibleRows := Max(0, Count - TopIndex);
    var UncoveredTop := Min(ClientHeight, VisibleRows * ItemH);
    if UncoveredTop < ClientHeight then
    begin
      var BackgroundColor := DP_COLOR_SURFACE;
      if FUseOwnBackground then BackgroundColor := Color;
      var Background := CreateSolidBrush(ColorToRGB(BackgroundColor));
      try
        var Bounds := Rect(0, UncoveredTop, ClientWidth, ClientHeight);
        FillRect(HDC(Message.WParam), Bounds, Background);
      finally
        DeleteObject(Background);
      end;
    end;
    Message.Result := 1;
    Exit;
  end;
  if (Message.Msg = WM_STYLECHANGING) and (Message.WParam = WPARAM(GWL_STYLE)) and (Message.LParam <> 0) then
    PStyleStruct(Message.LParam)^.styleNew := PStyleStruct(Message.LParam)^.styleNew and not WS_VSCROLL;
  if (Message.Msg = CN_DRAWITEM) and (Message.LParam <> 0) then
  begin
    var Draw := PDrawItemStruct(Message.LParam);
    var OriginalState := Draw^.itemState;
    var ItemBounds := Draw^.rcItem;
    var TargetDC := Draw^.hDC;
    var Buffer := FRowBuffer;
    Draw^.itemState := OriginalState and not ODS_FOCUS;
    try
      // Keep the native item coordinates for the non-virtual category list.
      if (Style = lbVirtualOwnerDraw) and (TargetDC <> 0) and not ItemBounds.IsEmpty then
      begin
        if Buffer = nil then
        begin
          FRowBuffer := TBitmap.Create;
          Buffer := FRowBuffer;
        end;
        if (Buffer.Width <> ItemBounds.Width) or (Buffer.Height <> ItemBounds.Height) then
          Buffer.SetSize(ItemBounds.Width, ItemBounds.Height);
        Draw^.hDC := Buffer.Canvas.Handle;
        Draw^.rcItem := Rect(0, 0, Buffer.Width, Buffer.Height);
      end;
      inherited;
      if Draw^.hDC <> TargetDC then
        BitBlt(TargetDC, ItemBounds.Left, ItemBounds.Top, Buffer.Width, Buffer.Height,
          Draw^.hDC, 0, 0, SRCCOPY);
    finally
      Draw^.itemState := OriginalState;
      Draw^.hDC := TargetDC;
      Draw^.rcItem := ItemBounds;
    end;
    Exit;
  end;
  {$IFDEF QA_HOOK}if (Message.Msg = WM_MOUSEWHEEL) and (FScroll <> nil) then QAWheelLog := QAWheelLog + Format(' lw%d:%s c=%d vr=%d ch=%d ih=%d h=%d', [TopIndex, BoolToStr((FScroll <> nil) and FScroll.Visible, True), Count, FScroll.FVisibleRows, ClientHeight, ItemHeight, Handle]);{$ENDIF}
  if (Message.Msg = WM_MOUSEWHEEL) and (FScroll <> nil) and FScroll.Visible then
  begin
    if Owner is TFrmIPTV then TFrmIPTV(Owner).FLastCatalogInteraction := GetTickCount64;
    Inc(FWheelDelta, SmallInt(HiWord(Message.WParam)));
    var Steps := FWheelDelta div WHEEL_DELTA;
    FWheelDelta := FWheelDelta mod WHEEL_DELTA;
    if Steps <> 0 then
    begin
      TopIndex := EnsureRange(TopIndex - Steps * 3, 0, Max(0, Count - FScroll.FVisibleRows));
      UpdateScroll;
      // The clipped rail list does not always receive the native scroll paint;
      // repaint it (and its custom bar) now so the wheel is visible at once.
      RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_ERASE or RDW_UPDATENOW);
      FScroll.Invalidate;
    end;
    Message.Result := 0;
    Exit;
  end;
  inherited;
  case Message.Msg of
    WM_SIZE, WM_KEYDOWN, WM_VSCROLL, LB_SETCURSEL:
      UpdateScroll;
    LB_SETTOPINDEX:
      if (FScroll = nil) or not FScroll.FDragging then UpdateScroll;
  end;
end;

procedure TFrmIPTV.CreateWnd;
begin
  inherited;
  SetWindowsAnimation(Handle,False); // on again once it is shown whole
end;

function TIPTVChannel.QualityRank: Integer;
begin
  if FQualityRank = 0 then
  begin
    FQualityRank := 1;
    var Match := TRegEx.Match(Name,
      '(?<![A-Z0-9])(4K|UHD|2160P?|FHD|1080[PI]?|HD|720P?|SD|[45]80[PI]?|576[PI]?)(?![A-Z0-9])',
      [roIgnoreCase]);
    while Match.Success do
    begin
      var Tag := UpperCase(Match.Value);
      var Rank := 2;
      if (Tag = '4K') or (Tag = 'UHD') or StartsText('2160', Tag) then Rank := 5
      else if (Tag = 'FHD') or StartsText('1080', Tag) then Rank := 4
      else if (Tag = 'HD') or StartsText('720', Tag) then Rank := 3;
      FQualityRank := Max(FQualityRank, Rank);
      Match := Match.NextMatch;
    end;
  end;
  Result := FQualityRank;
end;

function TIPTVChannel.QualityLabel: string;
const Labels: array[1..5] of string = ('','SD','HD','FHD','4K');
begin
  Result := Labels[QualityRank];
end;

function CompareChannelNames(Left, Right: PWideChar): Integer; stdcall;
  external 'shlwapi.dll' name 'StrCmpLogicalW';

procedure TFrmIPTV.AfterConstruction;
  function MakeListCard(Host: TWinControl): TModernCardPanel;
  begin
    Result := TModernCardPanel.Create(Self);
    Result.Parent := Host;
    Result.AlignWithMargins := True;
    Result.Margins.SetBounds(6, 4, 6, 6);
    Result.Align := alClient;
    Result.CardColor := DP_COLOR_SURFACE;
    Result.BorderColor := DP_COLOR_BORDER;
    Result.CornerRadius := 12;
    Result.OnMouseDown := DragWindowSurface;
  end;

  function SearchCard(Edit: TEdit; Host: TWinControl): TModernCardPanel;
  begin
    Result := MakeListCard(Host);
    Result.Align := alNone;
    Result.AlignWithMargins := False;
    Result.CardColor := DP_COLOR_ELEVATED;
    Result.CornerRadius := 8;
    Edit.Parent := Result;
    Edit.BorderStyle := bsNone;
    Edit.Color := DP_COLOR_ELEVATED;
    Edit.Font.Color := DP_COLOR_TEXT;
    if PlayerIsArabic then
    begin
      Edit.TextHint := #$0628#$062D#$062B;
      Edit.BiDiMode := bdRightToLeft;
    end
    else Edit.TextHint := Translate('Search');
    var Glyph := TLabel.Create(Result);
    Glyph.Parent := Result;
    Glyph.AutoSize := False;
    Glyph.Transparent := True;
    Glyph.Layout := tlCenter;
    Glyph.Alignment := taCenter;
    Glyph.Font.Name := 'Segoe MDL2 Assets';
    Glyph.Font.Color := DP_COLOR_MUTED;
    Glyph.Caption := #$E721;
    Glyph.FocusControl := Edit;
  end;
  function SidebarLabel(Host: TWinControl; const Text: string; Size: Integer; Bold: Boolean): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Host;
    Result.AutoSize := False;
    Result.Transparent := True;
    Result.Layout := tlCenter;
    Result.Font.Size := Size;
    if Bold then Result.Font.Style := [fsBold]
    else Result.Font.Color := DP_COLOR_MUTED;
    if PlayerIsArabic then Result.Alignment := taRightJustify;
    Result.Caption := Translate(Text);
  end;
var OldSearchHost: TWinControl;
begin
  inherited;
  // The connect page is one plain page: its fields stand on it directly.
  for var Field in TArray<TControl>.Create(lblServerUrl, edtServerUrl, btnBrowseFile, lblUsernameOrMac,
    edtUsernameOrMac, lblPassword, edtPassword, chkRememberPortal) do Field.Parent := pnlHubCard;
  grpCredentials.Visible := False;
  lblHubTitle.Visible := False;
  lblHubSubtitle.Visible := False;
  // The rail shows the choice; the radio buttons behind it keep the state.
  grpConnType.Visible := False;
  lstCategories.DoubleBuffered := False;
  lstCategories.ParentDoubleBuffered := False;
  lstChannels.DoubleBuffered := False;
  lstChannels.ParentDoubleBuffered := False;
  pnlTop.ParentBackground := False;
  pnlBottom.ParentBackground := False;
  pnlMain.ParentBackground := False;
  pnlCategories.ParentBackground := False;
  pnlCategories.DoubleBuffered := True;
  pnlCategories.ParentDoubleBuffered := False;
  pnlChannelInfo.ParentBackground := False;
  FLastAppliedSection := -1;
  FLastAppliedCatIndex := -1;
  ApplyPlayerAppearance(Self);
  ApplyPlayerChrome(Self);
  pnlTop.OnMouseDown := DragWindowSurface;
  pnlMain.OnMouseDown := DragWindowSurface;
  pnlBottom.OnMouseDown := DragWindowSurface;
  pnlCategories.OnMouseDown := DragWindowSurface;
  pnlChannelInfo.OnMouseDown := DragWindowSurface;
  pnlWelcomeHub.OnMouseDown := DragWindowSurface;
  pnlHubCard.OnMouseDown := DragWindowSurface;
  FCategoryCard := MakeListCard(pnlCategories);
  FChannelCard := MakeListCard(pnlMain);
  lblCatTitle.Parent := FCategoryCard;
  lstCategories.Parent := FCategoryCard;
  lstCategories.AlignWithMargins := True;
  lstCategories.Margins.SetBounds(8, 37, 8, 8);
  lstCategories.Align := alClient;
  lstChannels.Parent := FChannelCard;
  lstChannels.AlignWithMargins := True;
  lstChannels.Margins.SetBounds(8, 37, 8, 6);
  lstCategories.InstallScroll;
  lstChannels.InstallScroll;
  pnlChannelInfo.Parent := FChannelCard;
  pnlChannelInfo.AlignWithMargins := True;
  pnlChannelInfo.Margins.SetBounds(8, 0, 8, 8);
  FChannelHeading := TLabel.Create(Self);
  FChannelHeading.Parent := FChannelCard;
  FChannelHeading.Caption := Translate('Channels');
  FChannelHeading.Font.Assign(lblCatTitle.Font);
  FChannelHeading.AutoSize := False;
  FChannelHeading.OnMouseDown := DragWindowSurface;
  lblCatTitle.OnMouseDown := DragWindowSurface;
  FLibraryGrid := TIPTVLibraryGrid.Create(Self);
  FLibraryGrid.Parent := FChannelCard;
  FLibraryGrid.Align := alClient;
  FLibraryGrid.AlignWithMargins := True;
  FLibraryGrid.Margins.SetBounds(8, 37, 8, 6);
  FLibraryGrid.FixedCols := 0;
  FLibraryGrid.FixedRows := 0;
  FLibraryGrid.BorderStyle := bsNone;
  FLibraryGrid.Color := DP_COLOR_SURFACE;
  FLibraryGrid.StyleElements := [];
  FLibraryGrid.Options := [];
  FLibraryGrid.ScrollBars := ssNone;
  FLibraryGrid.DoubleBuffered := True;
  FLibraryGrid.DefaultDrawing := False;
  FLibraryGrid.OnDrawCell := DrawLibraryCell;
  FLibraryGrid.OnSelectCell := SelectLibraryCell;
  FLibraryGrid.OnDblClick := lstChannelsDblClick;
  FLibraryGrid.OnMouseMove := LibraryMouseMove;
  FLibraryGrid.OnMouseLeave := LibraryMouseLeave;
  FLibraryGrid.OnMouseUp := LibraryMouseUp;
  FLibraryGrid.OnTopLeftChanged := UpdateLibraryScroll;
  FLibraryGrid.Visible := True;
  lstChannels.Visible := False;
  FLibraryScroll := TIPTVScrollBar.Create(Self);
  FLibraryScroll.Parent := FChannelCard;
  FLibraryScroll.FOnScroll := ScrollLibrary;
  FGridToggle := TModernVectorButton.Create(Self);
  FGridToggle.Parent := FChannelCard;
  TModernVectorButton(FGridToggle).CaptionPointSize := 8.25;
  FGridToggle.PremiumIcon := True;
  FGridToggle.IconKind := ikPlaylist;
  FGridToggle.Hint := Translate('List view');
  FGridToggle.ShowHint := True;
  FGridToggle.OnClick := ToggleLibraryView;
  FLibraryRail := FCategoryCard;
  FLibraryRail.Visible := not pnlWelcomeHub.Visible;
  FLibraryRail.Parent := pnlCategories;
  FLibraryRail.CardColor := DP_COLOR_BG;
  FLibraryRail.BorderColor := DP_COLOR_BORDER;
  FLibraryRail.CornerRadius := 12;
  FLibraryRail.DoubleBuffered := True;
  FLibraryRail.ParentDoubleBuffered := False;
  // The navigation rail is positioned by a single layout owner. Never alternate
  // between alClient/alLeft/alRight during animation: that makes VCL re-align
  // the entire child tree at the end of every intermediate width.
  FLibraryRail.Align := alNone;
  FLibraryRail.AlignWithMargins := False;
  FLibraryRail.Anchors := [akLeft, akTop];
  FLibraryRail.OnMouseDown := DragWindowSurface;
  FNavigationToggle := TModernVectorButton.Create(Self);
  FNavigationToggle.Parent := FLibraryRail;
  FNavigationToggle.PremiumIcon := True;
  FNavigationToggle.IconKind := ikPlaylist;
  FNavigationToggle.Hint := Translate('Categories');
  FNavigationToggle.ShowHint := True;
  FNavigationToggle.OnClick := ToggleNavigation;
  FBrandIcon := TModernVectorButton.Create(Self);
  FBrandIcon.Parent := FLibraryRail;
  FBrandIcon.PremiumIcon := True;
  FBrandIcon.IconKind := ikTV;
  FBrandIcon.SubtleBadge := True;
  FBrandTitle := SidebarLabel(FLibraryRail, 'IPTV Studio', 11, True);
  FBrandSubtitle := SidebarLabel(FLibraryRail, 'Media library', 8, False);
  if PlayerIsArabic then FBrandSubtitle.Caption := #$0645#$0643#$062A#$0628#$0629#$0020#$0627#$0644#$0648#$0633#$0627#$0626#$0637;
  FLibrarySummary := MakeListCard(FLibraryRail);
  FLibrarySummary.Align := alNone;
  FLibrarySummary.AlignWithMargins := False;
  FLibrarySummary.CardColor := DP_COLOR_ELEVATED;
  FLibraryCountTitle := SidebarLabel(FLibrarySummary, 'Channels in library', 8, False);
  if PlayerIsArabic then FLibraryCountTitle.Caption := #$0642#$0646#$0648#$0627#$062A#$0020#$0627#$0644#$0645#$0643#$062A#$0628#$0629;
  FLibraryCountBadge := MakeListCard(FLibrarySummary);
  FLibraryCountBadge.Align := alNone;
  FLibraryCountBadge.AlignWithMargins := False;
  FLibraryCountBadge.CardColor := DP_COLOR_BG;
  FLibraryCountBadge.CornerRadius := 8;
  FLibraryCount := SidebarLabel(FLibraryCountBadge, '0', 10, True);
  FLibraryCount.Alignment := taCenter;
  FLibraryCount.Font.Color := DP_COLOR_ACCENT;
  FProfileRule := MakeListCard(FLibraryRail);
  FProfileRule.Align := alNone;
  FProfileRule.AlignWithMargins := False;
  FProfileRule.CardColor := DP_COLOR_BORDER;
  FProfileRule.BorderColor := DP_COLOR_BORDER;
  FProfileRule.CornerRadius := 0;
  InitializeFlyoutCatalog;
  FChannelFlyout := MakeListCard(Self);
  FChannelFlyout.Align := alNone;
  FChannelFlyout.CardColor := FLibraryRail.CardColor;
  FChannelFlyout.BorderColor := FLibraryRail.BorderColor;
  FChannelFlyout.CornerRadius := FLibraryRail.CornerRadius;
  FChannelFlyout.OnMouseDown := nil;
  FChannelFlyout.AlignWithMargins := False;
  FChannelFlyout.Visible := False;
  FChannelFlyoutTitle := SidebarLabel(FChannelFlyout, '', 10, True);
  FChannelFlyoutClose := TModernVectorButton.Create(Self);
  FChannelFlyoutClose.Parent := FChannelFlyout;
  FChannelFlyoutClose.PremiumIcon := True;
  FChannelFlyoutClose.IconKind := ikClose;
  FChannelFlyoutClose.CornerRadius := TitleButtonRadius;
  FChannelFlyoutClose.Hint := Translate('Close');
  FChannelFlyoutClose.ShowHint := True;
  FChannelFlyoutClose.OnClick := CloseChannelFlyout;
  FFlyoutSearch := TEdit.Create(Self);
  FFlyoutSearchCard := SearchCard(FFlyoutSearch, FChannelFlyout);
  FFlyoutSearch.OnChange := FilterFlyout;
  FFlyoutSearch.OnKeyDown := FlyoutKeyDown;
  FChannelFlyoutList := TIPTVListBox.Create(Self);
  FChannelFlyoutList.Parent := FChannelFlyout;
  FChannelFlyoutList.FUseOwnBackground := True;
  FChannelFlyoutList.ParentColor := False;
  FChannelFlyoutList.Color := FLibraryRail.CardColor;
  FChannelFlyoutList.Style := lbVirtualOwnerDraw;
  FChannelFlyoutList.ItemHeight := MulDiv(33, CurrentPPI, 96);
  FChannelFlyoutList.OnDrawItem := DrawFlyoutChannel;
  FChannelFlyoutList.OnDblClick := PlayFlyoutChannel;
  FChannelFlyoutList.OnKeyDown := FlyoutKeyDown;
  FChannelFlyoutList.OnMouseMove := FlyoutMouseMove;
  FChannelFlyoutList.OnMouseLeave := FlyoutMouseLeave;
  FChannelFlyoutList.OnMouseUp := FlyoutMouseUp;
  FFlyoutHotIndex := -1;
  FChannelFlyoutList.InstallScroll;
  FChannelFlyoutList.FScroll.FRailTrack := True;
  FNavigationWidth := 252;
  FNavigationBody := TPanel.Create(Self);
  FNavigationBody.Parent := FLibraryRail;
  FNavigationBody.BevelOuter := bvNone;
  FNavigationBody.ParentBackground := False;
  FNavigationBody.DoubleBuffered := True;
  FNavigationBody.ParentDoubleBuffered := False;
  FNavigationBody.Color := FLibraryRail.CardColor;
  // Clip the accordion with ONE stable viewport. Its children keep their
  // target size while only the viewport height moves; the list box no longer
  // receives a WM_SIZE and recalculates scrollbars at every animation tick.
  FAccordionViewport := TPanel.Create(Self);
  FAccordionViewport.Parent := FNavigationBody;
  FAccordionViewport.BevelOuter := bvNone;
  FAccordionViewport.ParentBackground := False;
  FAccordionViewport.Color := FLibraryRail.CardColor;
  FAccordionViewport.DoubleBuffered := True;
  FAccordionViewport.ParentDoubleBuffered := False;
  FAccordionViewport.Visible := False;
  OldSearchHost := edtSearch.Parent;
  FTopSearchCard := SearchCard(edtSearch, pnlTop);
  FResultCountCard := MakeListCard(pnlTop);
  FResultCountCard.Align := alNone;
  FResultCountCard.AlignWithMargins := False;
  FResultCountCard.CardColor := DP_COLOR_ELEVATED;
  FResultCountCard.CornerRadius := 9;
  lblChannelCount.Parent := FResultCountCard;
  lblChannelCount.AutoSize := False;
  lblChannelCount.Align := alClient;
  lblChannelCount.Alignment := taCenter;
  lblChannelCount.Layout := tlCenter;
  FResultBadge := MakeListCard(FResultCountCard);
  FResultBadge.Align := alNone;
  FResultBadge.AlignWithMargins := False;
  FResultBadge.CardColor := DP_COLOR_BG;
  FResultBadge.CornerRadius := 8;
  FResultNumber := SidebarLabel(FResultBadge, '', 9, True);
  FResultNumber.Align := alClient;
  FResultNumber.Alignment := taCenter;
  FResultNumber.Font.Color := DP_COLOR_ACCENT;
  FResultUnit := SidebarLabel(FResultCountCard, '', 9, False);
  if OldSearchHost is TModernCardPanel then OldSearchHost.Hide;
  lblSearch.Hide;
  FCategorySearch := TEdit.Create(Self);
  FCategorySearch.Parent := FLibraryRail;
  FCategorySearch.BorderStyle := bsNone;
  FCategorySearch.TextHint := lblSearch.Caption;
  if PlayerIsArabic then FCategorySearch.BiDiMode := bdRightToLeft;
  FCategorySearch.Color := DP_COLOR_ELEVATED;
  FCategorySearch.Font.Color := DP_COLOR_TEXT;
  FCategorySearchCard := SearchCard(FCategorySearch, FAccordionViewport);
  FCategorySearch.OnChange := FindCategory;
  FVisibleCategories := TIPTVListBox.Create(Self);
  FVisibleCategories.Parent := FAccordionViewport;
  FVisibleCategories.Style := lbOwnerDrawFixed;
  FVisibleCategories.ItemHeight := lstCategories.ItemHeight;
  FVisibleCategories.FUseOwnBackground := True;
  FVisibleCategories.ParentColor := False;
  FVisibleCategories.Color := FLibraryRail.CardColor;
  FVisibleCategories.OnDrawItem := lstCategoriesDrawItem;
  FVisibleCategories.OnClick := ChooseVisibleCategory;
  FVisibleCategories.OnMouseMove := CategoryMouseMove;
  FVisibleCategories.OnMouseLeave := CategoryMouseLeave;
  FCategoryHotIndex := -1;
  FVisibleCategories.InstallScroll;
  FVisibleCategories.FScroll.FRailTrack := True;
  lstCategories.Hide;
  FQuality := TPlayerDropList.Create(Self);
  FQuality.Parent := FChannelCard;
  FSort := TPlayerDropList.Create(Self);
  FSort.Parent := FChannelCard;
  if PlayerIsArabic then
  begin
    FQuality.Items.Add(#$0643#$0644#$0020#$0627#$0644#$062C#$0648#$062F#$0627#$062A);
    FSort.Items.Add(#$0627#$0644#$062A#$0631#$062A#$064A#$0628#$0020#$0627#$0644#$0623#$0635#$0644#$064A);
    FSort.Items.Add(#$0627#$0644#$0627#$0633#$0645#$0020#$0041#$2013#$005A);
    FSort.Items.Add(#$0627#$0644#$0627#$0633#$0645#$0020#$005A#$2013#$0041);
    FSort.Items.Add(#$0627#$0644#$062C#$0648#$062F#$0629#$0020#$0627#$0644#$0623#$0639#$0644#$0649);
  end
  else
  begin
    FQuality.Items.Add(Translate('All qualities'));
    FSort.Items.Add(Translate('Original order'));
    FSort.Items.Add(Translate('Name A-Z'));
    FSort.Items.Add(Translate('Name Z-A'));
    FSort.Items.Add(Translate('Highest quality'));
  end;
  FQuality.Items.AddStrings(['4K', 'FHD', 'HD', 'SD']);
  FQuality.ItemIndex := 0;
  FSort.ItemIndex := 0;
  FQuality.OnChange := ChangeLibraryFilters;
  FSort.OnChange := ChangeLibraryFilters;
  FSearchOverlay := MakeListCard(FChannelCard);
  FSearchOverlay.Align := alNone;
  FSearchOverlay.Visible := False;
  FOverlaySearch := TEdit.Create(Self);
  FOverlaySearch.Parent := FSearchOverlay;
  FOverlaySearch.BorderStyle := bsNone;
  FOverlaySearch.TextHint := lblSearch.Caption;
  if PlayerIsArabic then FOverlaySearch.BiDiMode := bdRightToLeft;
  FOverlaySearch.Color := DP_COLOR_ELEVATED;
  FOverlaySearch.Font.Color := DP_COLOR_TEXT;
  FOverlaySearchCard := SearchCard(FOverlaySearch, FSearchOverlay);
  FOverlaySearch.OnChange := OverlaySearchChange;
  FOverlaySearch.OnKeyDown := edtSearchKeyDown;
  FSearchClose := TPlayerTextButton.Create(Self);
  FSearchClose.Parent := FSearchOverlay;
  FSearchClose.Caption := #$00D7;
  FSearchClose.OnClick := ToggleSearchOverlay;
  edtSearch.OnDblClick := ToggleSearchOverlay;
  for var Index := 0 to High(FLibrarySections) do
  begin
    var Button := TModernVectorButton.Create(Self);
    FLibrarySections[Index] := Button;
    Button.Parent := FNavigationBody;
    Button.NavigationRow := True;
    if PlayerIsArabic then Button.BiDiMode := bdRightToLeft;
    Button.Tag := Index;
    Button.ShowHint := True;
    TModernVectorButton(Button).CaptionPointSize := 8.25;
    Button.OnClick := ChangeLibrarySection;
  end;
  FLibrarySections[0].Caption := Translate('Home');
  if PlayerIsArabic then FLibrarySections[0].Caption := #$0627#$0644#$0631#$0626#$064A#$0633#$064A#$0629;
  FLibrarySections[1].Caption := Translate('Live TV');
  FLibrarySections[2].Caption := Translate('Movies / VOD');
  FLibrarySections[3].Caption := Translate('Series');
  FLibrarySections[4].Caption := Translate('Favorites');
  for var Index := 0 to High(FLibrarySections) do
  begin
    FLibrarySections[Index].Hint := FLibrarySections[Index].Caption;
  end;
  for var PremiumNavIndex := Low(FLibrarySections) to High(FLibrarySections) do
    if Assigned(FLibrarySections[PremiumNavIndex]) then
      FLibrarySections[PremiumNavIndex].PremiumIcon := True;
  FLibrarySections[0].IconKind := ikHome;
  FLibrarySections[1].IconKind := ikLiveBroadcast;
  FLibrarySections[2].IconKind := ikFilm;
  FLibrarySections[3].IconKind := ikSeries;
  FLibrarySections[4].IconKind := ikHeart;
  for var Index := Low(FSectionArrows) to High(FSectionArrows) do
  begin
    var Arrow := TModernVectorButton.Create(Self);
    FSectionArrows[Index] := Arrow;
    Arrow.Parent := FNavigationBody;
    Arrow.NavigationArrow := True;
    Arrow.Tag := Index;
    Arrow.PremiumIcon := True;
    Arrow.IconKind := ikChevronRight;
    Arrow.Caption := #$203A;
    if PlayerIsArabic then
    begin
      Arrow.IconKind := ikChevronLeft;
      Arrow.Caption := #$2039;
    end;
    Arrow.Hint := FLibrarySections[Index].Caption;
    Arrow.ShowHint := True;
    Arrow.OnClick := ToggleChannelFlyout;
    Arrow.OnMouseEnter := ArrowMouseEnter;
    Arrow.OnMouseLeave := ArrowMouseLeave;
    FLibrarySections[Index].NavigationHasArrow := True;
  end;
  FSwitchProfile := TModernVectorButton.Create(Self);
  FSwitchProfile.Parent := FNavigationBody;
  FLibrarySummary.Parent := FNavigationBody;
  FProfileRule.Parent := FNavigationBody;
  FSwitchProfile.PremiumIcon := True;
  FSwitchProfile.IconKind := ikProfile;
  FSwitchProfile.NavigationRow := True;
  FSwitchProfile.Caption := 'Profile';
  if PlayerIsArabic then
  begin
    FSwitchProfile.Caption := #$0627#$0644#$0645#$0644#$0641#$0020#$0627#$0644#$0634#$062E#$0635#$064A;
    FSwitchProfile.BiDiMode := bdRightToLeft;
  end;
  FSwitchProfile.Hint := Translate('Switch profile');
  FSwitchProfile.ShowHint := True;
  FSwitchProfile.OnClick := btnSwitchServerClick;
  FProfilePicture := TPaintBox.Create(Self);
  FProfilePicture.Parent := FNavigationBody;
  FProfilePicture.OnPaint := PaintSidebarProfile;
  FProfilePicture.OnClick := btnSwitchServerClick;
  FProfilePicture.Cursor := crHandPoint;
  FHubProfiles := TPlayerTextButton.Create(Self);
  FHubProfiles.Parent := pnlHubCard;
  FHubProfiles.Caption := Translate('Saved profiles');
  FHubProfiles.OnClick := btnSwitchServerClick;
  FHomeHero := MakeListCard(FChannelCard);
  FHomeHero.Align := alNone;
  FHomeHero.CardColor := DP_COLOR_ELEVATED;
  FHomeHero.Visible := False;
  FHeroTitle := TLabel.Create(Self);
  FHeroTitle.Parent := FHomeHero;
  FHeroTitle.AutoSize := False;
  FHeroTitle.ShowAccelChar := False;
  FHeroTitle.EllipsisPosition := epEndEllipsis;
  FHeroTitle.Font.Name := PlayerUIFont;
  FHeroTitle.Font.Size := 15;
  FHeroTitle.Font.Color := DP_COLOR_TEXT;
  FHeroTitle.OnMouseDown := DragWindowSurface;
  FHeroMeta := TLabel.Create(Self);
  FHeroMeta.Parent := FHomeHero;
  FHeroMeta.AutoSize := False;
  FHeroMeta.ShowAccelChar := False;
  FHeroMeta.EllipsisPosition := epEndEllipsis;
  FHeroMeta.Font.Name := PlayerUIFont;
  FHeroMeta.Font.Size := 9;
  FHeroMeta.Font.Color := DP_COLOR_MUTED;
  FHeroMeta.OnMouseDown := DragWindowSurface;
  FHeroArt := TPaintBox.Create(Self);
  FHeroArt.Parent := FHomeHero;
  FHeroArt.OnPaint := PaintFeaturedArt;
  FHeroArt.OnMouseDown := DragWindowSurface;
  FHeroPlay := TPlayerTextButton.Create(Self);
  FHeroPlay.Parent := FHomeHero;
  FHeroPlay.Caption := Translate('Continue watching');
  FHeroPlay.IsAccent := True;
  FHeroPlay.OnClick := PlayFeatured;
  FRecentTab := TPlayerTextButton.Create(Self);
  FRecentTab.Parent := FChannelCard;
  FRecentTab.Caption := Translate('Recently viewed');
  FRecentTab.OnClick := ChangeHomeShelf;
  FRecentTab.Visible := False;
  FFavoriteTab := TPlayerTextButton.Create(Self);
  FFavoriteTab.Parent := FChannelCard;
  FFavoriteTab.Caption := Translate('Favorites');
  FFavoriteTab.OnClick := ChangeHomeShelf;
  FFavoriteTab.Visible := False;
  FHomeEmpty := TLabel.Create(Self);
  FHomeEmpty.Parent := FChannelCard;
  FHomeEmpty.AutoSize := False;
  FHomeEmpty.Alignment := taCenter;
  FHomeEmpty.Font.Name := PlayerUIFont;
  FHomeEmpty.Font.Size := 10;
  FHomeEmpty.Font.Color := DP_COLOR_TEXT;
  FHomeEmpty.Visible := False;
  TModernVectorButton(FLibrarySections[0]).IsActive := True;
  btnWatch.Caption := Translate('Play');
  btnSwitchServer.Caption := Translate('Sources');
  btnCopyUrl.Caption := Translate('Copy URL');
  btnEPG.Caption := Translate('TV Guide');
  btnCheckHealth.Caption := Translate('Check Stream');
  btnRecordStream.Caption := Translate('Record');
  lblInfoName.AutoSize := False;
  lblInfoName.EllipsisPosition := epEndEllipsis;
  lblInfoEPG.AutoSize := False;
  lblInfoEPG.EllipsisPosition := epEndEllipsis;
  lblInfoUrl.AutoSize := False;
  lblInfoUrl.EllipsisPosition := epEndEllipsis;
  lblInfoBadge.AutoSize := False;
  lblInfoBadge.EllipsisPosition := epEndEllipsis;
  for var ActionButton in TArray<TPlayerTextButton>.Create(btnSwitchServer, btnAddM3U,
    btnConnectXtream, btnOpenLocalM3U, btnRefresh, btnExportM3U, btnWatch,
    btnFav, btnCopyUrl, btnEPG, btnCheckHealth, btnRecordStream, btnClose) do
  begin
    ActionButton.Font.Size := 10;
    if PlayerIsEnglish then ActionButton.Font.Size := 11;
  end;
  btnWatch.Font.Style := [fsBold];
  btnSwitchServer.UseGlyph(ugLayers);
  btnAddM3U.UseGlyph(ugLink);
  btnConnectXtream.UseGlyph(ugServer);
  btnOpenLocalM3U.UseGlyph(ugFolder);
  btnRefresh.UseGlyph(ugUpdate);
  btnExportM3U.UseGlyph(ugOpen);
  btnWatch.UseGlyph(ugPlay);
  btnFav.UseGlyph(ugHeart);
  btnCopyUrl.UseGlyph(ugLink);
  btnEPG.UseGlyph(ugCalendar);
  btnCheckHealth.UseGlyph(ugShield);
  btnRecordStream.UseGlyph(ugFilm);
  btnAddM3U.Caption := Translate('M3U URL');
  btnConnectXtream.Caption := Translate('Xtream Codes');
  btnOpenLocalM3U.Caption := Translate('Open File');
  btnExportM3U.Caption := Translate('Export');
  if PlayerIsArabic then
  begin
    FHeroTitle.Alignment := taRightJustify;
    FHeroMeta.Alignment := taRightJustify;
    btnAddM3U.Caption := Translate('M3U URL');
    pnlCategories.Align := alRight;
    lblCatTitle.Alignment := taRightJustify;
    FChannelHeading.Alignment := taRightJustify;
    lblInfoName.Alignment := taRightJustify;
    lblInfoEPG.Alignment := taRightJustify;
    lblInfoUrl.Alignment := taRightJustify;
    lblInfoBadge.Alignment := taLeftJustify;
    edtServerUrl.BiDiMode := bdLeftToRight;
    edtUsernameOrMac.BiDiMode := bdLeftToRight;
    edtPassword.BiDiMode := bdLeftToRight;
    lblHubTitle.Alignment := taRightJustify;
    lblHubSubtitle.Alignment := taRightJustify;
    lblServerUrl.Alignment := taRightJustify;
    lblUsernameOrMac.Alignment := taRightJustify;
    lblPassword.Alignment := taRightJustify;
    lblPortalHint.Alignment := taRightJustify;
  end;
  pnlHubCard.Align := alClient;
  pnlHubCard.ParentBackground := False;
  pnlHubCard.Color := DP_COLOR_SURFACE;
  pnlHubCard.DoubleBuffered := True;
  FHubRail := TChoiceRail.Create(Self);
  FHubRail.Parent := pnlHubCard;
  for var Index := 0 to 4 do
    FHubRail.Add(SourceGlyphs[Index], Translate(SourceNames[Index]), Translate(SourceNotes[Index]));
  FHubRail.OnChange := ChooseSource;
  FHubHeading := THeading.Create(Self);
  FHubHeading.Parent := pnlHubCard;
  for var Index := 0 to High(FHubCards) do
  begin
    FHubCards[Index] := TPageCard.Create(Self);
    FHubCards[Index].Parent := pnlHubCard;
    FHubCards[Index].SendToBack; // behind what is on it
  end;
  FHubCards[2].Tell(ugKey, Translate('Remember this account'), Translate('Remember credentials for fast reconnect'));
  FHubCards[2].Switch := chkRememberPortal;
  chkRememberPortal.Caption := '';
  for var Index := 0 to High(Samples) do
  begin
    var Tile := TGlyphTile.Create(Self);
    Tile.Parent := pnlHubCard;
    Tile.Beside := True;
    Tile.Row := True;
    Tile.Glyph := Samples[Index].Glyph;
    Tile.Caption := Samples[Index].Name;
    Tile.Note := Translate(Samples[Index].Note);
    Tile.Tag := Index;
    Tile.OnClick := PlaySample;
    FSampleTiles[Index] := Tile;
  end;
  for var L in TArray<TLabel>.Create(lblServerUrl, lblUsernameOrMac, lblPassword) do
  begin
    L.AutoSize := False;
    L.Font.Color := DP_COLOR_MUTED;
  end;
  btnBrowseFile.UseGlyph(ugFolder);
  btnConnectPortal.UseGlyph(ugPlug);
  FHubProfiles.CornerRadius := AnswerRadius;
  FHubProfiles.UseGlyph(ugPeople);
  rbConnTypeClick(nil);
  FLibraryMinimum := Point(MulDiv(920, CurrentPPI, 96), MulDiv(640, CurrentPPI, 96));
  OnResize := LayoutStudio;
  LayoutStudio(nil);
  // Permanent renderer (not a transition overlay). The old VCL grid and rail
  // remain as backing view-model controls; they are never shown above this
  // surface and are not animated. Only the top/bottom toolbars stay in VCL.
  FStudioSurface := TIPTVStudioSurface.Create(Self);
  FStudioSurface.Parent := Self;
  FMoreButton := TPlayerTextButton.Create(Self);
  FMoreButton.UseGlyph(ugMore);
  FMoreButton.IconOnly := True;
  FMoreButton.Hint := Translate('More');
  FMoreButton.ShowHint := True;
  FMoreButton.OnClick := ShowMore;
  btnRefresh.IconOnly := True;
  btnRefresh.Hint := btnRefresh.Caption;
  btnRefresh.ShowHint := True;
  FTopSearchCard.Parent := FStudioSurface;
  for var Tool in TArray<TPlayerTextButton>.Create(FMoreButton, btnRefresh, btnWatch, btnFav, btnEPG,
    btnRecordStream, btnCopyUrl, btnCheckHealth) do
  begin
    Tool.Parent := FStudioSurface;
    if Tool <> FMoreButton then Tool.HelpKeyword := 'oncard';
    if Tool.Hint = '' then Tool.Hint := Tool.Caption;
    Tool.ShowHint := True;
  end;
  btnRefresh.Visible := False; // it stands first in the More menu
  FSort.Parent := FStudioSurface;
  FQuality.Parent := FStudioSurface;
  PositionStudioSurface;
  FitWindow;
  FStudioSurface.Visible := not pnlWelcomeHub.Visible;
  if FStudioSurface.Visible then FStudioSurface.BringToFront;
  FStudioSurface.RefreshInputBounds;
end;

procedure TFrmIPTV.DragWindowSurface(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button <> mbLeft) or (WindowState <> wsNormal) then Exit;
  ReleaseCapture;
  SendMessage(Handle, WM_SYSCOMMAND, SC_MOVE or HTCAPTION, 0);
end;

procedure TFrmIPTV.OpenSourcePicker;
begin
  // "Open Live TV and IPTV" always offers the source hub (owner request); the
  // loaded library stays in memory and the hub's Cancel returns to it. A
  // direct reconnect belongs to the per-source entries (Stalker / MAC ...).
  ShowConnectionHub(True);
end;

procedure TFrmIPTV.GuideAnswerTimeout(Sender: TObject);
begin
  FGuideAnswerTimer.Enabled := False;
  if FRequestedGuideID = '' then Exit;
  FRequestedGuideID := '';
  if Visible then
    PlayerMessage(IPTVText('The provider did not send the programme guide in time. Please try again.',
      'لم يرسل المزود دليل البرامج في الوقت المناسب. حاول مرة أخرى.'));
end;

procedure TFrmIPTV.OpenProgrammeGuide;
begin
  // Tools > Program Guide: the guide of the selected channel of the loaded
  // source; without a source the hub is shown to connect one first.
  if (FChannels = nil) or (FChannels.Count = 0) then
  begin
    ShowConnectionHub(True);
    Exit;
  end;
  ShowConnectionHub(False);
  TThread.ForceQueue(nil, procedure
    begin
      if Visible and (FChannels.Count > 0) then btnEPGClick(nil);
    end);
end;

procedure TFrmIPTV.OpenConnectionSource(Kind: Integer);
const
  SourceKeys: array[0..4] of string = ('Xtream', 'StalkerMac', 'M3UUrl', 'LocalFile', 'Demo');
begin
  if not InRange(Kind, Low(SourceKeys), High(SourceKeys)) then Exit;
  // Saved accounts of this source: the pinned one (or the only one) opens
  // directly, several unpinned ones are offered in the account picker; with
  // none saved the connection form is shown as before.
  if (Kind <= 2) and OpenSavedProfiles(True, SourceKeys[Kind]) then Exit;
  FProfileName := '';
  LoadPortalProfile(SourceKeys[Kind]);
  SelectConnectionSource(Kind);
  if (Kind = 4) or (chkRememberPortal.Checked and
      (Trim(edtServerUrl.Text) <> '') and (edtServerUrl.Text <> 'http://')) then
    btnConnectPortalClick(nil);
end;

procedure TFrmIPTV.SelectConnectionSource(Kind: Integer);
begin
  case Kind of
    0: rbXtream.Checked:=True;
    1: rbStalkerMac.Checked:=True;
    2: rbM3UUrl.Checked:=True;
    3: rbLocalFile.Checked:=True;
    4: rbDemo.Checked:=True;
  else Exit;
  end;
  FSection := 0;
  FCategoriesCollapsed := True;
  for var Index := 0 to High(FLibrarySections) do
    if Assigned(FLibrarySections[Index]) then FLibrarySections[Index].IsActive := Index = 0;
  ShowConnectionHub(True);
  rbConnTypeClick(nil);
end;

function TFrmIPTV.SourceRadio(Index: Integer): TRadioButton;
begin
  case Index of
    0: Result := rbXtream;
    1: Result := rbStalkerMac;
    2: Result := rbM3UUrl;
    3: Result := rbLocalFile;
  else Result := rbDemo;
  end;
end;

procedure TFrmIPTV.ChooseSource(Sender: TObject);
begin
  if FRequest <> nil then Exit;
  for var Index := 0 to 4 do
    if SourceRadio(Index).Checked then
    begin
      FTyped[Index, 0] := edtServerUrl.Text;
      FTyped[Index, 1] := edtUsernameOrMac.Text;
    end;
  SourceRadio(FHubRail.ItemIndex).Checked := True;
  edtServerUrl.Text := FTyped[FHubRail.ItemIndex, 0];
  edtUsernameOrMac.Text := FTyped[FHubRail.ItemIndex, 1];
  rbConnTypeClick(nil);
end;

// The connect page is a small window of its own size; the library gets its
// room, and the place and size it had, back.
procedure TFrmIPTV.FitWindow;
begin
  var Hub := pnlWelcomeHub.Visible;
  if (FHubRail = nil) or (Hub = FHubSized) then Exit;
  FHubSized := Hub;
  var Area := Screen.MonitorFromWindow(Handle).WorkareaRect;
  var Middle := BoundsRect.CenterPoint;
  var W := FLibraryBounds.Width; var H := FLibraryBounds.Height;
  if Hub then
  begin
    FLibraryMaximized := WindowState = wsMaximized;
    if FLibraryMaximized then WindowState := wsNormal;
    FLibraryBounds := BoundsRect;
    Middle := BoundsRect.CenterPoint;
    W := Width - ClientWidth + MulDiv(780, CurrentPPI, 96);
    H := Height - ClientHeight + MulDiv(488, CurrentPPI, 96);
    Constraints.MinWidth := 0; Constraints.MinHeight := 0;
  end
  else if FLibraryBounds.IsEmpty then Exit;
  W := Min(W, Area.Width); H := Min(H, Area.Height);
  Constraints.MaxWidth := 0; Constraints.MaxHeight := 0;
  if not Hub then begin Constraints.MinWidth := 0; Constraints.MinHeight := 0; end;
  SetBounds(EnsureRange(Middle.X - W div 2, Area.Left, Area.Right - W),
    EnsureRange(Middle.Y - H div 2, Area.Top, Area.Bottom - H), W, H);
  HoldWindowSize(Self, Hub);
  if Hub then
  begin
    Constraints.MinWidth := W; Constraints.MaxWidth := W;
    Constraints.MinHeight := H; Constraints.MaxHeight := H;
  end;
  if not Hub then
  begin
    Constraints.MinWidth := Min(FLibraryMinimum.X, Area.Width);
    Constraints.MinHeight := Min(FLibraryMinimum.Y, Area.Height);
    if FLibraryMaximized then WindowState := wsMaximized;
  end;
end;

procedure TFrmIPTV.PlaySample(Sender: TObject);
begin
  if FRequest <> nil then Exit;
  var Index := TControl(Sender).Tag;
  btnConnectPortalClick(nil);
  if Index < FChannels.Count then PlayChannel(FChannels[Index]);
end;

// The library shows itself once, whole: what was watched is asked for first,
// and the connect window stands until that answer is there (or a moment is over).
procedure TFrmIPTV.BeginOpening;
begin
  ReadKept;
  FOpening := True;
  if FOpeningTimer=nil then
  begin
    FOpeningTimer := TTimer.Create(Self);
    FOpeningTimer.OnTimer := FinishOpening;
  end;
  FOpeningTimer.Enabled := False;
  FOpeningTimer.Interval := 350; // then the shape of Home stands for it
  FOpeningTimer.Enabled := True;
  RefreshIndexedCatalog(False);
end;

// The channels are here. Whatever way they came, Home is shown when it is whole.
procedure TFrmIPTV.RevealLibrary;
begin
  if FOpening then Exit;
  ReadKept;
  if pnlWelcomeHub.Visible and IPTVSubsystemReady and (CurrentSourceKey<>'') then BeginOpening
  else ShowConnectionHub(False);
end;

procedure TFrmIPTV.FinishOpening(Sender: TObject);
begin
  if Assigned(FOpeningTimer) then FOpeningTimer.Enabled := False;
  if not FOpening then Exit;
  FOpening := False;
  if FClosingForm or not pnlWelcomeHub.Visible then Exit;
  ShowConnectionHub(False);
  if Assigned(FProfilePicture) then UpdateSidebarProfile; // the title names the source from the first moment
end;

// What this source looked like the last time: its page is laid out with it
// before anything has been read.
procedure TFrmIPTV.ReadKept;
begin
  if FKeptFor=CurrentSourceKey then Exit;
  FKeptFor := CurrentSourceKey;
  FHomeAskedAt := GetTickCount64;
  FLiveKept := 0; FHomeShape := 0;
  if FKeptFor='' then Exit;
  var Ini := TAppSettings.Create(GetIniPath);
  try
    FLiveKept := Ini.ReadInteger('LiveTotals',FKeptFor,0);
    FHomeShape := Ini.ReadInteger('HomeShapes',FKeptFor,0);
  finally Ini.Free; end;
end;

procedure TFrmIPTV.KeepHomeShape(Amount: Integer; Live: Boolean);
begin
  ReadKept;
  FHomeAnswered := FKeptFor;
  var Shape := Min(Amount,48)*2+Ord(Live and (Amount>0));
  if (Shape=FHomeShape) or (FKeptFor='') then Exit;
  FHomeShape := Shape;
  var Ini := TAppSettings.Create(GetIniPath);
  try Ini.WriteInteger('HomeShapes',FKeptFor,Shape); finally Ini.Free; end;
end;

procedure TFrmIPTV.KeepLiveTotal;
begin
  if Assigned(FChannelPolicy) and FChannelPolicy.HasLimits then Exit;
  var Total := 0;
  for var Pair in FSectionGroups do
    if StartsText('Live TV'#9,Pair.Key) then Inc(Total,Pair.Value);
  if (Total=0) or (Total=FLiveKept) then Exit;
  FLiveKept := Total;
  var Ini := TAppSettings.Create(GetIniPath);
  try Ini.WriteInteger('LiveTotals',CurrentSourceKey,Total); finally Ini.Free; end;
end;

procedure TFrmIPTV.ShowConnectionHub(Value: Boolean);
begin
  FOpening := False;
  if Assigned(FOpeningTimer) then FOpeningTimer.Enabled := False;
  // The window takes another size and other contents: seen only when all of it is painted.
  var Hidden: BOOL := HandleAllocated and IsWindowVisible(Handle) and (pnlWelcomeHub.Visible<>Value);
  var Covered := Hidden and Succeeded(DwmSetWindowAttribute(Handle,DWMWA_CLOAK,@Hidden,SizeOf(Hidden)));
  try
  if Assigned(FStudioSurface) then FStudioSurface.Visible := not Value;
  pnlCategories.Visible := not Value;
  if Assigned(FLibraryRail) then FLibraryRail.Visible := not Value;
  pnlMain.Visible := not Value;
  // Both bars are gone: the library carries its own tools.
  pnlTop.Visible := False;
  pnlBottom.Visible := False;
  pnlWelcomeHub.Visible := Value;
  FitWindow;
  if Assigned(FChannelFlyout) then CloseChannelFlyout(nil);
  if Value and Assigned(FSearchOverlay) then FSearchOverlay.Hide;
  if not Value and Assigned(FProfilePicture) then UpdateSidebarProfile;
  if Value then pnlWelcomeHub.BringToFront
  else if Assigned(FLibraryRail) then FLibraryRail.BringToFront;
  Realign;
  pnlCategories.Realign;
  pnlMain.Realign;
  LayoutStudio(nil);
  if Assigned(FStudioSurface) then
  begin
    PositionStudioSurface;
    if not Value then
    begin
      FStudioSurface.BringToFront;
      FStudioSurface.RefreshInputBounds;
    end;
  end;
  finally
    if Covered then
    begin
      RedrawWindow(Handle,nil,0,RDW_INVALIDATE or RDW_ERASE or RDW_ALLCHILDREN or RDW_UPDATENOW);
      Hidden := False;
      DwmSetWindowAttribute(Handle,DWMWA_CLOAK,@Hidden,SizeOf(Hidden));
    end;
  end;
end;

// The number itself is drawn beside the name of the section.
procedure TFrmIPTV.LayoutResultCount;
begin
  if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
end;

procedure TFrmIPTV.PlaceSearchField;
begin
  var Side := MulDiv(30, CurrentPPI, 96);
  for var I := 0 to FTopSearchCard.ControlCount - 1 do
    if FTopSearchCard.Controls[I] is TLabel then
      FTopSearchCard.Controls[I].SetBounds(IfThen(PlayerIsArabic, FTopSearchCard.ClientWidth - Side, 0), 0, Side, FTopSearchCard.ClientHeight);
  edtSearch.SetBounds(IfThen(PlayerIsArabic, MulDiv(8, CurrentPPI, 96), Side + MulDiv(2, CurrentPPI, 96)),
    Max(2, (FTopSearchCard.ClientHeight - edtSearch.Height) div 2),
    Max(1, FTopSearchCard.ClientWidth - Side - MulDiv(10, CurrentPPI, 96)), edtSearch.Height);
end;

procedure TFrmIPTV.ShowMore(Sender: TObject);
const
  Names: array[0..6] of string = ('Refresh', '-', 'Connect another source...', 'Saved profiles', 'Open File', 'Export', '-');
begin
  var Menu := TPopupMenu(FindComponent('IPTVMoreMenu'));
  if (Menu <> nil) and PlayerMenuJustClosed(Menu.Items) then Exit;
  if Menu = nil then
  begin
    Menu := TPopupMenu.Create(Self);
    Menu.Name := 'IPTVMoreMenu';
    for var I := 0 to High(Names) do
    begin
      var Item := TMenuItem.Create(Menu);
      Item.Caption := Names[I];
      if Names[I]<>'-' then Item.Caption := Translate(Names[I]);
      Item.Tag := I;
      Item.OnClick := MoreClick;
      Menu.Items.Add(Item);
    end;
    var Sizes := TMenuItem.Create(Menu);
    Sizes.Name := 'IPTVCardsInRow';
    Sizes.Caption := Translate('Cards in a row');
    for var Count := 1 to 10 do
    begin
      var Choice := TMenuItem.Create(Menu);
      Choice.Tag := IfThen(Count=1,0,Count);
      if Count=1 then Choice.Caption := Translate('Automatic') else Choice.Caption := IntToStr(Count);
      Choice.RadioItem := True;
      Choice.OnClick := CardsInRowClick;
      Sizes.Add(Choice);
    end;
    Menu.Items.Insert(1,Sizes);
    // The library tools in their groups, one step away instead of two.
    AddLibraryActionItems(Menu.Items, LibraryActionClick, FGroupLiveChannels);
  end;
  Menu.Items[0].Enabled := btnRefresh.Enabled;
  for var Choice in TMenuItem(Menu.FindComponent('IPTVCardsInRow')) do Choice.Checked := Choice.Tag=FCardsInRow;
  ShowPlayerMenu(Self, Menu.Items, FMoreButton.ClientToScreen(Point(IfThen(PlayerIsArabic, FMoreButton.Width, 0),
    FMoreButton.Height + MulDiv(4, CurrentPPI, 96))), 0, nil, PlayerIsArabic);
end;

procedure TFrmIPTV.SetCardsInRow(Value: Integer);
begin
  if Value=FCardsInRow then Exit;
  FCardsInRow := Value;
  var Ini := TAppSettings.Create(GetIniPath);
  try Ini.WriteInteger('LibraryView','CardsInRow',Value); finally Ini.Free; end;
  if not Assigned(FStudioSurface) then Exit;
  FStudioSurface.ClearCardRasters;
  FStudioSurface.SetRowFlowScrollPos((FStudioSurface.FFirstItem div FStudioSurface.VisibleColumns)*FStudioSurface.RowFlowRowPitch);
  FStudioSurface.Invalidate;
  ScheduleArtwork;
end;

procedure TFrmIPTV.CardsInRowClick(Sender: TObject);
begin
  SetCardsInRow(TMenuItem(Sender).Tag);
end;

procedure TFrmIPTV.MoreClick(Sender: TObject);
begin
  case TMenuItem(Sender).Tag of
    0: btnRefreshClick(btnRefresh);
    2: ShowConnectionHub(True);
    3: btnSwitchServerClick(nil);
    4: btnOpenLocalM3UClick(nil);
    5: btnExportM3UClick(nil);
  end;
end;

procedure TFrmIPTV.LayoutStudio(Sender: TObject);
var Scale: Integer;
  procedure Place(C: TControl; X, Y, W, H: Integer);
  begin
    if (C is TEdit) and (C.Parent is TModernCardPanel) then C := C.Parent;
    if PlayerIsArabic and Assigned(C.Parent) and
       ((C.Parent = grpCredentials) or (C.Parent = grpConnType) or
        (C.Parent = pnlBottom) or (C.Parent = pnlTop) or (C.Parent = pnlHubCard) or
        (C.Parent = pnlChannelInfo)) then
      X := MulDiv(C.Parent.ClientWidth, 96, Scale) - X - W;
    var PX := MulDiv(X, Scale, 96);
    var PY := MulDiv(Y, Scale, 96);
    var PW := MulDiv(W, Scale, 96);
    var PH := MulDiv(H, Scale, 96);
    if (C.Left <> PX) or (C.Top <> PY) or (C.Width <> PW) or
       (C.Height <> PH) then
      C.SetBounds(PX, PY, PW, PH);
  end;

  procedure PlaceSearch(Card: TModernCardPanel; Edit: TEdit; X, Y, W, H: Integer);
  begin
    Place(Card, X, Y, W, H);
    var IconX := 5;
    var EditX := 30;
    if PlayerIsArabic then
    begin
      IconX := W - 28;
      EditX := 7;
    end;
    for var Index := 0 to Card.ControlCount - 1 do
      if Card.Controls[Index] is TLabel then Place(Card.Controls[Index], IconX, 0, 23, H);
    Edit.SetBounds(MulDiv(EditX, Scale, 96), Max(2, (Card.ClientHeight - Edit.Height) div 2),
      MulDiv(Max(1, W - 37), Scale, 96), Edit.Height);
  end;
  procedure LayoutRail;
  begin
    var NavWidth := MulDiv(FLibraryRail.ClientWidth, 96, Scale);
    var NavHeight := MulDiv(FLibraryRail.ClientHeight, 96, Scale);
    // Expose labels once clipping has enough space, not at 190 px. A late
    // threshold makes the entire navigation suddenly pop in/out.
    var Expanded := NavWidth >= 94;
    var TargetCategoryHeight := 0;
    if not FNavigationCollapsed and not FCategoriesCollapsed and (FSection in [1, 2, 3]) then
      TargetCategoryHeight := 43 + MulDiv(
        EnsureRange(FVisibleCategories.Count, 1, 10) * FVisibleCategories.ItemHeight, 96, Scale);
    if FCategoryTargetHeight <> TargetCategoryHeight then
    begin
      // The real VCL accordion has only stable layouts. The paint-only
      // overlay interpolates the visible height, never the child ListBox.
      FCategoryTargetHeight := TargetCategoryHeight;
      FCategoryHeight := TargetCategoryHeight;
    end;
    var CategoryHeight := Max(0, FCategoryHeight);
    var ShowCategories := (CategoryHeight > 0) and Expanded;
    var MenuX := NavWidth - 43;
    if PlayerIsArabic then MenuX := 9;
    var MenuBlend := EnsureRange((NavWidth - 66) / (252 - 66), 0.0, 1.0);
    var CenteredMenuX := (NavWidth - 34) div 2;
    MenuX := CenteredMenuX + Round((MenuX - CenteredMenuX) * MenuBlend);
    Place(FNavigationToggle, MenuX, 12, 34, 32);
    FBrandIcon.Visible := Expanded;
    FBrandTitle.Visible := Expanded;
    FBrandSubtitle.Visible := Expanded;
    var BrandX := 12;
    var BrandLabelX := 57;
    if PlayerIsArabic then
    begin
      BrandX := NavWidth - 49;
      BrandLabelX := 47;
    end;
    Place(FBrandIcon, BrandX, 11, 37, 37);
    Place(FBrandTitle, BrandLabelX, 10, Max(1, NavWidth - 104), 23);
    Place(FBrandSubtitle, BrandLabelX, 33, Max(1, NavWidth - 104), 16);
    var BodyHeight := Max(1, NavHeight - 69);
    Place(FNavigationBody, 2, 59, Max(1, NavWidth - 4), BodyHeight);
    NavWidth := NavWidth - 4;
    NavHeight := BodyHeight;
    FNavigationOverflow := Max(0, 337 + CategoryHeight - NavHeight);
    FNavigationOffset := EnsureRange(FNavigationOffset, 0, FNavigationOverflow);
    // Animate only the clip height. Search and virtual list have their FINAL
    // geometry, preventing scrollbar thrash and poster/list reflow on ticks.
    FAccordionViewport.Visible := ShowCategories;
    FCategorySearchCard.Visible := (FCategoryTargetHeight > 0) or (CategoryHeight > 0);
    FVisibleCategories.Visible := (FCategoryTargetHeight > 43) or (CategoryHeight > 0);
    var CategoryY := 50 + FSection * 44 - FNavigationOffset;
    if (FCategoryTargetHeight > 0) or (CategoryHeight > 0) then
    begin
      var ClipWidth := Max(1, NavWidth - 28);
      // Clip the expanded-size search/list instead of resizing their child
      // HWNDs and custom scrollbars on every rail frame.
      var StableChildWidth := 252 - 4 - 28;
      Place(FAccordionViewport, 14, CategoryY, ClipWidth, Max(1, CategoryHeight));
      PlaceSearch(FCategorySearchCard, FCategorySearch, 0, 0, StableChildWidth, 28);
      var ListHeight := Max(1, FCategoryTargetHeight - 43);
      // When collapsing, retain the previous content height until fully
      // hidden; changing the list geometry mid-collapse would visibly shake.
      if FCategoryTargetHeight = 0 then
        ListHeight := Max(1, FCategoryListHeight);
      var ScrollWidth := MulDiv(16, Scale, 96);
      var ListWidth := StableChildWidth;
      var ListX := 0;
      if FVisibleCategories.Count * FVisibleCategories.ItemHeight > MulDiv(ListHeight, Scale, 96) then
      begin
        ListWidth := Max(1, ListWidth - MulDiv(ScrollWidth, 96, Scale));
        if PlayerIsArabic then Inc(ListX, MulDiv(ScrollWidth, 96, Scale));
      end;
      var PreviousWidth := FVisibleCategories.Width;
      Place(FVisibleCategories, ListX, 34, ListWidth, ListHeight);
      FCategoryListHeight := FVisibleCategories.Height;
      if PreviousWidth <> FVisibleCategories.Width then
      begin
        FVisibleCategories.Invalidate;
        if Assigned(FVisibleCategories.FScroll) then
          FVisibleCategories.FScroll.Invalidate;
      end;
    end;
    for var Index := 0 to High(FLibrarySections) do
    begin
      var Y := 7 + Index * 44 - FNavigationOffset;
      if ShowCategories and (Index > FSection) then Inc(Y, CategoryHeight);
      FLibrarySections[Index].Visible := True;
      // This geometry is continuous over the whole 66..252 px interval.
      var ButtonWidth := Max(46, NavWidth - 16);
      Place(FLibrarySections[Index], (NavWidth - ButtonWidth) div 2,
        Y, ButtonWidth, 36);
      if Index in [1, 2, 3] then
      begin
        var ArrowX := NavWidth - 39;
        if PlayerIsArabic then ArrowX := 11;
        FSectionArrows[Index].Visible := NavWidth >= 170;
        Place(FSectionArrows[Index], ArrowX, Y + 3, 28, 30);
      end;
    end;
    var FooterY := Max(238 + CategoryHeight, NavHeight - 97) - FNavigationOffset;
    FLibrarySummary.Visible := Expanded;
    FProfileRule.Visible := Expanded;
    FSwitchProfile.Visible := True;
    FProfilePicture.Visible := FProfileImage <> nil;
    Place(FLibrarySummary, 12, FooterY, Max(1, NavWidth - 24), 38);
    var BadgeX := 10;
    var CountTextX := 84;
    if PlayerIsArabic then
    begin
      BadgeX := NavWidth - 102;
      CountTextX := 10;
    end;
    Place(FLibraryCountBadge, BadgeX, 7, 68, 24);
    Place(FLibraryCount, 0, 0, 68, 24);
    Place(FLibraryCountTitle, CountTextX, 7, Max(1, NavWidth - 119), 24);
    Place(FProfileRule, 13, FooterY + 47, Max(1, NavWidth - 26), 1);
    var ProfileExpandedY := FooterY + 55;
    var ProfileCollapsedY := Max(231, NavHeight - 45) - FNavigationOffset;
    var ExpandFraction := EnsureRange((NavWidth - 62) / 186.0, 0.0, 1.0);
    var ProfileY := Round(ProfileCollapsedY +
      (ProfileExpandedY - ProfileCollapsedY) * ExpandFraction);
    var ProfileWidth := Max(46, NavWidth - 16);
    Place(FSwitchProfile, (NavWidth - ProfileWidth) div 2,
      ProfileY, ProfileWidth, 36);
    var AvatarX := 17;
    if PlayerIsArabic then AvatarX := NavWidth - 46;
    if not Expanded then AvatarX := (NavWidth - 28) div 2;
    Place(FProfilePicture, AvatarX, ProfileY + 4, 28, 28);
    if FChannelFlyout.Visible then
    begin
      var RailOrigin := ScreenToClient(FLibraryRail.ClientToScreen(Point(0, 0)));
      var FlyoutX := RailOrigin.X + FLibraryRail.Width + MulDiv(8, Scale, 96);
      if PlayerIsArabic then FlyoutX := RailOrigin.X - FLibraryRail.Width - MulDiv(8, Scale, 96);
      var FlyoutW := FLibraryRail.Width;
      var FlyoutH := FLibraryRail.Height;
      if Assigned(FStudioSurface) and FStudioSurface.Visible then
      begin
        var Side := FStudioSurface.SideRect;
        RailOrigin := ScreenToClient(FStudioSurface.ClientToScreen(Side.TopLeft));
        FlyoutW := Side.Width;
        FlyoutH := Side.Height;
        FlyoutX := RailOrigin.X+FlyoutW+MulDiv(8,Scale,96);
        if PlayerIsArabic then FlyoutX := RailOrigin.X-FlyoutW-MulDiv(8,Scale,96);
      end;
      FChannelFlyout.SetBounds(FlyoutX, RailOrigin.Y, FlyoutW, FlyoutH);
      NavWidth := MulDiv(FChannelFlyout.ClientWidth, 96, Scale);
      NavHeight := MulDiv(FChannelFlyout.ClientHeight, 96, Scale);
      var CloseX := NavWidth - 43;
      var TitleX := 14;
      if PlayerIsArabic then
      begin
        CloseX := 10;
        TitleX := 49;
      end;
      Place(FChannelFlyoutTitle, TitleX, 10, NavWidth - 63, 26);
      Place(FChannelFlyoutClose, CloseX + 1, 10, TitleButtonWidth, TitleButtonHeight);
      PlaceSearch(FFlyoutSearchCard, FFlyoutSearch, 12, 45, NavWidth - 24, 30);
      var FlyoutListX := 12;
      if PlayerIsArabic then Inc(FlyoutListX, 16);
      Place(FChannelFlyoutList, FlyoutListX, 83, NavWidth - 40, Max(1, NavHeight - 95));
      FChannelFlyoutList.UpdateScroll;
    end;
  end;
begin
  if FInStudioLayout then Exit;
  FInStudioLayout := True;
  try
    Scale := CurrentPPI;
    SyncRailBounds;

    DisableAlign;
    pnlHubCard.DisableAlign;
  try
  pnlBottom.Height:=MulDiv(56,Scale,96);
  btnClose.SetBounds(pnlBottom.ClientWidth-MulDiv(128,Scale,96),MulDiv(12,Scale,96),MulDiv(104,Scale,96),MulDiv(32,Scale,96));
  if PlayerIsArabic then btnClose.Left := MulDiv(24, Scale, 96);
  var InfoWidth := MulDiv(pnlChannelInfo.ClientWidth, 96, Scale);
  var BadgeWidth := Min(250, InfoWidth div 2);
  Place(lblInfoName, 14, 8, InfoWidth - BadgeWidth - 38, 22);
  Place(lblInfoBadge, InfoWidth - BadgeWidth - 14, 10, BadgeWidth, 20);
  Place(lblInfoEPG, 14, 30, InfoWidth - 28, 18);
  Place(lblInfoUrl, 14, 49, InfoWidth - 28, 18);
  if Assigned(FCategoryCard) then
  begin
    lblCatTitle.Visible := False;
    FChannelHeading.SetBounds(MulDiv(16,Scale,96),MulDiv(12,Scale,96),
      Max(1, FChannelCard.ClientWidth - MulDiv(32,Scale,96)),MulDiv(24,Scale,96));
  end;
  if Assigned(FHomeEmpty) then
  begin
    var HostWidth := FChannelCard.ClientWidth;
    var Edge := MulDiv(12, Scale, 96);
    FHomeHero.SetBounds(Edge, MulDiv(75, Scale, 96), Max(1, HostWidth - Edge * 2),
      MulDiv(112, Scale, 96));
    var ArtWidth := Min(MulDiv(180, Scale, 96), HostWidth div 4);
    var ShelfTop := 75;
    if Assigned(FFeaturedChannel) then ShelfTop := 195;
    PlaceLocalized(FHeroTitle, Edge, MulDiv(15, Scale, 96), Max(1, FHomeHero.Width - Edge * 3 - ArtWidth),
      MulDiv(35, Scale, 96));
    PlaceLocalized(FHeroMeta, Edge, MulDiv(40, Scale, 96),
      Max(1, FHomeHero.Width - Edge * 3 - ArtWidth), MulDiv(17, Scale, 96));
    PlaceLocalized(FHeroArt, FHomeHero.Width - Edge - ArtWidth, Edge, ArtWidth, MulDiv(88, Scale, 96));
    PlaceLocalized(FHeroPlay, Edge, MulDiv(58, Scale, 96), MulDiv(156, Scale, 96), MulDiv(34, Scale, 96));
    PlaceLocalized(FRecentTab, Edge, MulDiv(ShelfTop, Scale, 96), MulDiv(128, Scale, 96), MulDiv(30, Scale, 96));
    PlaceLocalized(FFavoriteTab, MulDiv(148, Scale, 96), MulDiv(ShelfTop, Scale, 96),
      MulDiv(112, Scale, 96), MulDiv(30, Scale, 96));
    FHomeEmpty.SetBounds(Edge, MulDiv(ShelfTop + 48, Scale, 96), Max(1, HostWidth - Edge * 2),
      MulDiv(28, Scale, 96));
  end;
  pnlTop.Height := MulDiv(52, Scale, 96);
  LayoutResultCount;
  if Assigned(FGridToggle) then
  begin
    LayoutRail;
    var ContentWidth := MulDiv(FChannelCard.ClientWidth, 96, Scale);
    var SortWidth := Min(170, Max(100, (ContentWidth - 44) div 2));
    var SortX := 14;
    var QualityX := 22 + SortWidth;
    if PlayerIsArabic then
    begin
      SortX := ContentWidth - SortWidth - 14;
      QualityX := SortX - 128;
    end;
    if not Assigned(FStudioSurface) then
    begin
      Place(FSort, SortX, 39, SortWidth, 29);
      Place(FQuality, QualityX, 39, 120, 29);
    end;
    var PopupWidth := Min(MulDiv(FChannelCard.ClientWidth, 96, Scale) - 24, 390);
    var PopupX := 12;
    var EditX := 12;
    var CloseX := Max(12, PopupWidth - 40);
    if PlayerIsArabic then
    begin
      PopupX := MulDiv(FChannelCard.ClientWidth, 96, Scale) - PopupWidth - 12;
      EditX := 50;
      CloseX := 11;
    end;
    Place(FSearchOverlay, PopupX, 38, Max(1, PopupWidth), 55);
    PlaceSearch(FOverlaySearchCard, FOverlaySearch, EditX, 12, Max(1, PopupWidth - 62), 30);
    Place(FSearchClose, CloseX, 12, 29, 30);
    var ToggleX := FChannelCard.ClientWidth - MulDiv(48, Scale, 96);
    if PlayerIsArabic then ToggleX := MulDiv(12, Scale, 96);
    FGridToggle.SetBounds(ToggleX, MulDiv(5, Scale, 96),
      MulDiv(36, Scale, 96), MulDiv(28, Scale, 96));
    LayoutLibrary;
  end;
  if FHubRail <> nil then
  begin
    var Source := 0;
    for var Index := 0 to 4 do if SourceRadio(Index).Checked then Source := Index;
    FHubRail.ItemIndex := Source;
    if FConnectionNote <> '' then FHubHeading.Tell(Translate(SourceNames[Source]), FConnectionNote)
    else FHubHeading.Tell(Translate(SourceNames[Source]), Translate(SourceHelp[Source]));
    var PageW := MulDiv(pnlHubCard.ClientWidth, 96, Scale);
    var PageH := MulDiv(pnlHubCard.ClientHeight, 96, Scale);
    // The window title has its own strip above the page.
    var Top := 10;
    var X := 280; var W := PageW - X - 20;
    var ButtonY := PageH - 52;
    FHubRail.RowHeight := (ButtonY - 12 - Top - 16) div 5;
    Place(FHubRail, 16, Top, 244, ButtonY - 12 - Top);
    Place(FHubHeading, X + 2, Top + 2, W, 48);
    var Y := Top + 58;
    if (edtServerUrl.HelpKeyword = '') and (edtServerUrl.Parent is TModernCardPanel) then
      for var C in TArray<TControl>.Create(edtServerUrl, edtUsernameOrMac, edtPassword, btnBrowseFile, chkRememberPortal) do
        PutOnCard(C);
    // 320 units on every page: what one card does not need, the others take.
    var Sample := Source = 4;
    for var Index := 0 to High(FSampleTiles) do
    begin
      FSampleTiles[Index].Visible := Sample;
      Place(FSampleTiles[Index], X, Y + Index * 82, W, 74);
    end;
    for var Card in FHubCards do Card.Visible := not Sample;
    lblServerUrl.Visible := False; // the card says it
    lblUsernameOrMac.Visible := Source = 0;
    lblPassword.Visible := Source = 0;
    if edtServerUrl.Parent is TModernCardPanel then edtServerUrl.Parent.Visible := not Sample;
    edtServerUrl.Visible := not Sample;
    chkRememberPortal.Visible := not Sample;
    var First := IfThen(Source = 0, 106, 117);
    FHubCards[0].Tell(SourceGlyphs[Source], lblServerUrl.Caption, Translate(AddressNotes[Source]));
    FHubCards[1].Tell(AccountGlyphs[Source], Translate(AccountNames[Source]), Translate(AccountNotes[Source]));
    FHubCards[1].Chips := nil;
    if Source = 3 then FHubCards[1].Chips := ['M3U', 'M3U8', 'PLS'];
    Place(FHubCards[0], X, Y, W, First);
    Place(FHubCards[1], X, Y + First + 10, W, 234 - First);
    Place(FHubCards[2], X, Y + 254, W, 66);
    var Field := CardBody + 1 + (First - 106) div 2;
    Place(edtServerUrl, X + 14, Y + Field, W - 28 - IfThen(Source = 3, 136, 0), 36);
    Place(btnBrowseFile, X + W - 14 - 126, Y + Field, 126, 36);
    var Second := Y + First + 10;
    var Half := (W - 28 - 12) div 2;
    if Source = 0 then
    begin
      Place(lblUsernameOrMac, X + 15, Second + 54, Half, 18);
      Place(lblPassword, X + 15 + Half + 12, Second + 54, Half, 18);
      Place(edtUsernameOrMac, X + 14, Second + 76, Half, 36);
      Place(edtPassword, X + 14 + Half + 12, Second + 76, Half, 36);
    end
    else Place(edtUsernameOrMac, X + 14, Second + Field, W - 28, 36);
    Place(chkRememberPortal, X + W - 14 - 40, Y + 254 + 18, 40, 30);
    btnConnectPortal.Caption := Translate(IfThen(Source = 4, 'Open all', 'Connect'));
    if FRequest <> nil then btnConnectPortal.Caption := Translate('Connecting...');
    btnCancelHub.Caption := Translate(IfThen(FChannels.Count > 0, 'Back', 'Cancel'));
    var Answer := AnswerWidth([btnCancelHub, btnConnectPortal]);
    Place(btnConnectPortal, X + W - Answer, ButtonY, Answer, AnswerHeight);
    Place(btnCancelHub, X + W - 2 * Answer - AnswerGap, ButtonY, Answer, AnswerHeight);
    Place(FHubProfiles, 16, ButtonY, 244, AnswerHeight);
  end;
    finally
      pnlHubCard.EnableAlign;
      EnableAlign;
    end;
  finally
    FInStudioLayout := False;
  end;
  if Assigned(FStudioSurface) then PositionStudioSurface;
end;

function TFrmIPTV.GetIniPath: string;
begin
  Result := ExtractFilePath(ParamStr(0)) + 'VLCModern_IPTV.ini';
end;

procedure TFrmIPTV.FormCreate(Sender: TObject);
begin
  LocalizeDialogs(Self);
  FRecentChannels := TStringList.Create;
  var History := TAppSettings.Create(GetIniPath);
  try
    FRecentChannels.CommaText := History.ReadString(ViewerHistorySection,'Keys','');
    FCardsInRow := EnsureRange(History.ReadInteger('LibraryView','CardsInRow',0),0,10);
    if FCardsInRow=1 then FCardsInRow := 0;
    FGroupLiveChannels:=History.ReadBool('Catalog','GroupVerifiedChannels',True);
  finally
    History.Free;
  end;
  var LogoWindowOpen := True;
  FLogoWindowAlive := function: Boolean begin Result := LogoWindowOpen; end;
  FPictureAsked := TDictionary<string,UInt64>.Create;
  FCloseLogoWindow := procedure begin LogoWindowOpen := False; end;
  FRadioNextPage := 1;
  // The default is a little taller (two comfortable card rows); never taller
  // than the work area of small screens.
  if Height > Screen.WorkAreaHeight then Height := Screen.WorkAreaHeight;
  KeyPreview := True;
  OnKeyDown := LibraryToolsKeyDown;
  FPendingLibraryTimer := TTimer.Create(Self);
  FPendingLibraryTimer.Enabled := False;
  FPendingLibraryTimer.Interval := 200;
  FPendingLibraryTimer.OnTimer := PendingLibraryTick;
  FOfflineQueue := NewOfflineQueue;
  FGuide := TProgrammeGuide.Create;
  FProviderGuide := TProgrammeGuide.Create;
  FProviderGuideRequests := TDictionary<string,UInt64>.Create;
  FProviderGuideEmpty := TDictionary<string,UInt64>.Create;
  FStalkerSearchTimer := TTimer.Create(Self);
  FStalkerSearchTimer.Enabled := False;
  FStalkerSearchTimer.Interval := 350;
  FStalkerSearchTimer.OnTimer := CommitStalkerSearch;
  FChannels := TObjectList<TIPTVChannel>.Create(True);
  FStalkerTitleIDs := TDictionary<string, TIPTVChannel>.Create(TIStringComparer.Ordinal);
  FFilteredChannels := TIPTVChannelView.Create;
  FIndexedPages:=TObjectDictionary<Integer,TIndexedChannelPage>.Create([doOwnsValues]);
  FIndexedCursors:=TDictionary<Integer,TLibraryCursor>.Create;
  FIndexedCounts:=TDictionary<string,TLibraryCatalogCount>.Create;
  FIndexedPending:=TDictionary<Integer,Boolean>.Create;
  FIndexedRetry:=TDictionary<Integer,UInt64>.Create;
  FIndexedFailures:=TDictionary<Integer,Integer>.Create;
  FIndexedPlaceholder:=TIPTVChannel.Create;
  FIndexedPlaceholder.VirtualIndex:=-1;
  FIndexedPlaceholder.Name:=Translate('Loading...');
  FIndexedRefreshTimer:=TTimer.Create(Self);
  FIndexedRefreshTimer.Enabled:=False;
  FIndexedRefreshTimer.Interval:=125;
  FIndexedRefreshTimer.OnTimer:=IndexedRefreshTick;
  FIndexedRetryTimer:=TTimer.Create(Self);
  FIndexedRetryTimer.Enabled:=False; FIndexedRetryTimer.Interval:=250;
  FIndexedRetryTimer.OnTimer:=IndexedRetryTick;
  FCategories := TStringList.Create;
  FSectionGroups := TDictionary<string,Integer>.Create(TIStringComparer.Ordinal);
  FStalkerCatIDs := TDictionary<string, string>.Create(TIStringComparer.Ordinal);
  FLoadedStalkerCats := TDictionary<string, Boolean>.Create(TIStringComparer.Ordinal);
  FStalkerNextPage := TDictionary<string, Integer>.Create;
  FStalkerPageRows := TDictionary<string, Integer>.Create;
  FStalkerPageTotals := TDictionary<string, Integer>.Create;
  FStalkerEmptyPages := TDictionary<string, Integer>.Create;
  FStalkerPageStates := TDictionary<string, TStalkerPageState>.Create;
  FStalkerPageBackoff := TDictionary<string, TStalkerPageBackoff>.Create;
  FStalkerPageIDs := TObjectDictionary<string, TDictionary<string, Boolean>>.Create([doOwnsValues]);
  FStalkerPageOrder := TObjectDictionary<string,TList<string>>.Create([doOwnsValues]);
  FStalkerViewTracePath := GetEnvironmentVariable('VLC_IPTV_VIEW_TRACE');
  if FStalkerViewTracePath<>'' then
  begin
    FStalkerViewTrace := TStringList.Create;
    FStalkerViewTrace.Add('tick,epoch,kind,scope,query_hash,state,loaded,visible,total,next_page,first_ids_sha256');
  end;
  FCategories.Duplicates := dupIgnore;

  FRequestTimer := TTimer.Create(Self);
  FRequestTimer.Enabled := False;
  FRequestTimer.Interval := 100;
  FRequestTimer.OnTimer := DownloadTick;
  FGuideTimer := TTimer.Create(Self);
  FGuideTimer.Enabled := True;
  FGuideTimer.Interval := 15000;
  FGuideTimer.OnTimer := RefreshProgrammeGuide;
  FArtworkTimer := TTimer.Create(Self);
  FArtworkTimer.Enabled := False;
  FArtworkTimer.Interval := 160;
  FArtworkTimer.OnTimer := ArtworkTick;
  FArtworkThreads:=TObjectList<TArtworkWorker>.Create(True);
  FArtworkVisible := TDictionary<string,Boolean>.Create;
  FArtworkUse := TDictionary<string,UInt64>.Create;
  FArtworkPulseTimer := TTimer.Create(Self);
  FArtworkPulseTimer.Enabled := False;
  FArtworkPulseTimer.Interval := 33;
  FArtworkPulseTimer.OnTimer := ArtworkPulseTick;
  FMeasurePath := GetEnvironmentVariable('VLC_IPTV_MEASURE_TRACE');
  if FMeasurePath<>'' then
  begin
    FMeasureSalt := GetEnvironmentVariable('VLC_IPTV_MEASURE_SALT');
    if FMeasureSalt='' then FMeasureSalt := TGUID.NewGuid.ToString;
    FMeasureLog := TStringList.Create;
    FMeasureSeen := TDictionary<string,Boolean>.Create;
  end;

  lstCategories.OnDrawItem := lstCategoriesDrawItem;
  lstChannels.OnDrawItem := lstChannelsDrawItem;
  lstChannels.OnMouseMove := ChannelMouseMove;
  lstChannels.OnMouseLeave := ChannelMouseLeave;
  FChannelHotIndex := -1;
  lstChannels.OnKeyDown := lstChannelsKeyDown;
  edtSearch.OnKeyDown := edtSearchKeyDown;

  LoadPortalProfile;
  rbConnTypeClick(nil);
  ShowConnectionHub(True);
  pnlWelcomeHub.BringToFront;
end;

procedure TFrmIPTV.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FSubscriptionMonitor);
  if Assigned(FStudioSurface) then
  begin
    FStudioSurface.Stop;
    FStudioSurface.Visible := False;
  end;
  OnResize := nil;
  FreeAndNil(FProfileImage);
  if Assigned(FChannelFlyoutList) then FChannelFlyoutList.Count := 0;
  DestroyFlyoutCatalog;
  if Assigned(FLibraryGrid) then
  begin
    FLibraryGrid.OnDrawCell := nil;
    FLibraryGrid.OnTopLeftChanged := nil;
    FLibraryGrid.OnSelectCell := nil;
  end;
  if Assigned(FCloseLogoWindow) then FCloseLogoWindow();
  FClosingForm := True;
  ThawHomeSwap(nil);
  if Assigned(FArtworkThreads) then
  begin
    for var Worker in FArtworkThreads do Worker.CancelRequest;
    for var Worker in FArtworkThreads do
    begin
      // Execute can reset a cancellation issued just before the request starts.
      while WaitForSingleObject(Worker.Handle, 50)=WAIT_TIMEOUT do
        Worker.CancelRequest;
      TThread.RemoveQueuedEvents(Worker);
    end;
    FreeAndNil(FArtworkThreads);
  end;
  if FLibrarySyncToken<>nil then FLibrarySyncToken.Cancel;
  CancelIPTVTasks('library-query:'+UIntToStr(NativeUInt(Self))+':');
  if Assigned(FPendingLibraryTimer) then FPendingLibraryTimer.Enabled := False;
  if Assigned(FOfflineQueue) then
    for var PendingDownload in FOfflineQueue.Snapshot do FOfflineQueue.Pause(PendingDownload.ID);
  if Assigned(FOfflineThread) then
  begin FOfflineThread.WaitFor; FreeAndNil(FOfflineThread); end;
  PersistLibraryIndex;
  if Assigned(FArtworkResume) then FArtworkResume.Enabled := False;
  if Assigned(FArtworkPulseTimer) then FArtworkPulseTimer.Enabled := False;
  if Assigned(FMeasureLog) then
  begin
    try
      if FMeasureOverflow then FMeasureLog.Add('{"event":"overflow"}');
      FMeasureLog.SaveToFile(FMeasurePath,TEncoding.UTF8);
    except end;
    FreeAndNil(FMeasureLog);
  end;
  FMeasureSeen.Free;
  FArtworkVisible.Free;
  FArtworkUse.Free;
  DragAcceptFiles(Handle, False);
  // The window may be closing half built, after an error while it was made.
  if Assigned(FRequestTimer) then FRequestTimer.Enabled := False;
  if FRequest <> nil then CancelStalkerCatalogDownloads;
  FRequest := nil;
  CancelIPTVTasks('catalog:'+UIntToStr(NativeUInt(Self))+':');
  if Assigned(FIndexedRefreshTimer) then FIndexedRefreshTimer.Enabled:=False;
  if Assigned(FIndexedRetryTimer) then FIndexedRetryTimer.Enabled:=False;
  FFilteredChannels.Free;
  FIndexedCounts.Free; FreeAndNil(FKeptFeature); FSavedRows.Free; FSaveRows.Free; FSaveItems.Free; FIndexedPages.Free; FIndexedCursors.Free; FIndexedPending.Free; FIndexedRetry.Free; FIndexedFailures.Free;
  FIndexedPlaceholder.Free;
  FCategories.Free;
  FSectionGroups.Free;
  FStalkerCatIDs.Free;
  FLoadedStalkerCats.Free;
  FStalkerNextPage.Free;
  FStalkerPageRows.Free;
  FStalkerPageTotals.Free;
  FStalkerEmptyPages.Free;
  FStalkerPageStates.Free;
  FStalkerPageBackoff.Free;
  if Assigned(FStalkerRetryTimer) then FStalkerRetryTimer.Enabled := False;
  if Assigned(FStalkerViewTrace) then
  begin
    try FStalkerViewTrace.SaveToFile(FStalkerViewTracePath,TEncoding.UTF8); except end;
    FStalkerViewTrace.Free;
  end;
  FStalkerPageOrder.Free;
  FStalkerPageIDs.Free;
  FChannels.Free;
  FStalkerTitleIDs.Free;
  if Assigned(FStalkerSearchTimer) then FStalkerSearchTimer.Enabled := False;
  if Assigned(FGuideTimer) then FGuideTimer.Enabled := False;
  FChannelPolicy.Free;
  FProviderGuideRequests.Free;
  FProviderGuideEmpty.Free;
  FProviderGuide.Free;
  FGuide.Free;
  FLogoCache.Free;
  if Assigned(FArtworkTimer) then FArtworkTimer.Enabled := False;
  FArtworkRendered.Free;
  FArtworkTrace.Free;
  FLogoPending.Free;
  FArtworkFailures.Free;
  FArtworkMiss.Free; FPictureAsked.Free;
  FRecentChannels.Free;
end;

procedure TFrmIPTV.WMDropFiles(var Msg: TWMDropFiles);
var
  Count, Len, I: Integer;
  FileName, Ext: string;
begin
  Count := DragQueryFile(Msg.Drop, $FFFFFFFF, nil, 0);
  try
    for I := 0 to Count - 1 do
    begin
      Len := DragQueryFile(Msg.Drop, I, nil, 0);
      if Len > 0 then
      begin
        SetLength(FileName, Len);
        DragQueryFile(Msg.Drop, I, PChar(FileName), Len + 1);
        if FileExists(FileName) then
        begin
          Ext := LowerCase(ExtractFileExt(FileName));
          if MatchText(Ext, ['.m3u', '.m3u8', '.pls']) then
          begin
            ParseM3UFile(FileName);
            RevealLibrary;
            Break;
          end;
        end;
      end;
    end;
  finally
    DragFinish(Msg.Drop);
  end;
end;

const LockedAccountText = 'Windows can no longer open the saved details of this account. Enter them again exactly as before to keep its favourites and history.';

// Why the address is blank: not typed yet, or saved with a key Windows lost.
function TFrmIPTV.BlankAddressText: string;
begin
  Result := 'Please enter a valid Server or Playlist URL.';
  var Section := 'Portal_Xtream';
  if rbStalkerMac.Checked then Section := 'Portal_StalkerMac'
  else if rbM3UUrl.Checked then Section := 'Portal_M3UUrl';
  var Store := TAppSettings.Create(GetIniPath);
  try if (Trim(edtServerUrl.Text) = '') and Store.SecretLocked(Section, 'ServerUrl') then Result := LockedAccountText;
  finally Store.Free; end;
end;

procedure TFrmIPTV.LoadPortalProfile(const Source: string);
var
  Ini: TAppSettings;
  PType, Section: string;
begin
  Ini := TAppSettings.Create(GetIniPath);
  try
    PType := Ini.ReadString('Portal', 'LastType', 'Xtream');
    // Older builds remembered the playback samples; fall back to a real source.
    if SameText(PType, 'Demo') then
    begin
      PType := 'Xtream';
      for var Kind in TArray<string>.Create('StalkerMac', 'Xtream', 'M3UUrl', 'LocalFile') do
        if Ini.SectionExists('Portal_' + Kind) then begin PType := Kind; Break; end;
    end;
    if Source <> '' then
      Section := 'Portal_' + Source
    else
      Section := 'Portal_' + PType;
    if not Ini.SectionExists(Section) and ((Source = '') or SameText(Source, PType)) then
      Section := 'Portal';
    edtServerUrl.Text := Ini.ReadString(Section, 'ServerUrl', '');
    edtUsernameOrMac.Text := Ini.ReadString(Section, 'UsernameOrMac', '');
    edtPassword.Text := Ini.ReadString(Section, 'Password', '');
    chkRememberPortal.Checked := Ini.ReadBool(Section, 'Remember', True);

    if Source <> '' then Exit;
    if SameText(PType, 'StalkerMac') then rbStalkerMac.Checked := True
    else if SameText(PType, 'M3UUrl') then rbM3UUrl.Checked := True
    else if SameText(PType, 'LocalFile') then rbLocalFile.Checked := True
    else if SameText(PType, 'Demo') then rbDemo.Checked := True
    else rbXtream.Checked := True;
  finally
    Ini.Free;
  end;
end;

procedure TFrmIPTV.SavePortalProfile;
var
  Ini: TAppSettings;
  PType, Section: string;
begin
  if not chkRememberPortal.Checked then Exit;
  // Playback samples are a one-off demo: never the remembered source or a
  // saved profile, so "Open Live TV and IPTV" keeps the owner's own source.
  if rbDemo.Checked then Exit;
  Ini := TAppSettings.Create(GetIniPath);
  try
    if rbStalkerMac.Checked then PType := 'StalkerMac'
    else if rbM3UUrl.Checked then PType := 'M3UUrl'
    else if rbLocalFile.Checked then PType := 'LocalFile'
    else if rbDemo.Checked then PType := 'Demo'
    else PType := 'Xtream';

    Section := 'Portal_' + PType;
    Ini.WriteString('Portal', 'LastType', PType);
    Ini.WriteString(Section, 'ServerUrl', edtServerUrl.Text);
    Ini.WriteString(Section, 'UsernameOrMac', edtUsernameOrMac.Text);
    Ini.WriteString(Section, 'Password', edtPassword.Text);
    Ini.WriteBool(Section, 'Remember', True);
    var ProfileID := THashSHA2.GetHashString(PType + #10 + Trim(edtServerUrl.Text) +
      #10 + Trim(edtUsernameOrMac.Text));
    var ProfileSection := 'Profile_' + ProfileID;
    if FProfileName = '' then FProfileName := Ini.ReadString('Profiles', ProfileID, '');
    if FProfileName = '' then
    begin
      var Host := '';
      if SameText(PType, 'LocalFile') then Host := ExtractFileName(edtServerUrl.Text)
      else if not SameText(PType, 'Demo') then Host := TURI.Create(edtServerUrl.Text).Host;
      FProfileName := PType;
      if Host <> '' then FProfileName := Host;
    end;
    Ini.WriteString('Profiles', ProfileID, FProfileName);
    Ini.WriteString(ProfileSection, 'Type', PType);
    Ini.WriteString(ProfileSection, 'ServerUrl', edtServerUrl.Text);
    Ini.WriteString(ProfileSection, 'UsernameOrMac', edtUsernameOrMac.Text);
    Ini.WriteString(ProfileSection, 'Password', edtPassword.Text);
    FProfileName := '';
  finally
    Ini.Free;
  end;
end;

procedure TFrmIPTV.rbConnTypeClick(Sender: TObject);
  procedure FieldVisible(Edit: TEdit; Value: Boolean);
  begin
    Edit.Visible := Value;
    if Edit.Parent is TModernCardPanel then Edit.Parent.Visible := Value;
  end;
begin
  pnlHubCard.DisableAlign;
  grpCredentials.DisableAlign;
  try
  btnBrowseFile.Visible := rbLocalFile.Checked;
  lblPassword.Visible := rbXtream.Checked;
  FieldVisible(edtPassword, rbXtream.Checked);

  lblUsernameOrMac.Visible := not (rbLocalFile.Checked or rbDemo.Checked);
  FieldVisible(edtUsernameOrMac, lblUsernameOrMac.Visible);
  // Examples are hints inside empty fields, never text to be cleared first.
  if string(edtServerUrl.Text).EndsWith('://') then edtServerUrl.Text := '';
  if rbXtream.Checked then
  begin
    lblServerUrl.Caption := Translate('Server address');
    edtServerUrl.TextHint := 'http://server:8080';
    lblUsernameOrMac.Caption := Translate('Username');
    edtUsernameOrMac.TextHint := '';
    lblPassword.Caption := Translate('Password');
  end
  else if rbStalkerMac.Checked then
  begin
    lblServerUrl.Caption := Translate('Portal address');
    edtServerUrl.TextHint := 'http://server:8080/c/';
    lblUsernameOrMac.Caption := Translate('MAC address');
    edtUsernameOrMac.TextHint := '00:1A:79:00:00:00';
  end
  else if rbM3UUrl.Checked then
  begin
    lblServerUrl.Caption := Translate('Playlist link');
    edtServerUrl.TextHint := 'https://example.com/list.m3u';
    lblUsernameOrMac.Caption := Translate('Name (optional)');
    edtUsernameOrMac.TextHint := '';
  end
  else if rbLocalFile.Checked then
  begin
    lblServerUrl.Caption := Translate('Playlist file');
    edtServerUrl.TextHint := '';
  end;
  if Assigned(FRequestTimer) then LayoutStudio(nil);
  finally
    grpCredentials.EnableAlign;
    pnlHubCard.EnableAlign;
  end;
end;

procedure TFrmIPTV.btnBrowseFileClick(Sender: TObject);
begin
  if ExecutePlayerFileDialog(OpenDialogM3U) then
    edtServerUrl.Text := OpenDialogM3U.FileName;
end;

procedure TFrmIPTV.btnConnectPortalClick(Sender: TObject);
var
  SUrl, Mac, User, Pass: string;
begin
  if FRequest <> nil then Exit;
  SUrl := Trim(edtServerUrl.Text);
  User := Trim(edtUsernameOrMac.Text);
  Pass := Trim(edtPassword.Text);

  if rbDemo.Checked then
  begin
    ResetStalkerSource;
    FFilteredChannels.Clear;
    FFeaturedChannel := nil;
    FChannels.Clear;
    LoadDefaultStreams;
    FLastM3USource := '';
    LoadFavorites;
    RebuildCategories;
    FilterChannels;
    UpdateChannelInfoPanel;
    SavePortalProfile;
    RevealLibrary;
    Exit;
  end;

  if rbLocalFile.Checked then
  begin
    if (SUrl = '') or not FileExists(SUrl) then
    begin
      PlayerMessage('Please select a valid local .m3u / .m3u8 file.');
      Exit;
    end;
    ParseM3UFile(SUrl);
    if FChannels.Count > 0 then
    begin
      SavePortalProfile;
      RevealLibrary;
    end;
    Exit;
  end;

  if (SUrl = '') or (SUrl = 'http://') or (SUrl = 'https://') then
  begin
    PlayerMessage(Translate(BlankAddressText));
    Exit;
  end;
  if Pos('://', SUrl) = 0 then
  begin
    SUrl := 'http://' + SUrl; // as it is usually handed out: server:port
    edtServerUrl.Text := SUrl;
  end;

  if rbXtream.Checked then
  begin
    if (User = '') or (Pass = '') then
    begin
      PlayerMessage('Please enter both Username and Password for Xtream Codes.');
      Exit;
    end;
    while EndsText('/', SUrl) do SetLength(SUrl, Length(SUrl) - 1);
    SUrl := SUrl + '/get.php?username=' + TNetEncoding.URL.Encode(User) + '&password=' + TNetEncoding.URL.Encode(Pass) + '&type=m3u_plus&output=ts';
  end
  else if rbStalkerMac.Checked then
  begin
    Mac := Trim(edtUsernameOrMac.Text);
    if Mac = '' then
    begin
      PlayerMessage('Please enter your device MAC Address (e.g. 00:1A:79:B1:C2:D3).');
      Exit;
    end;
    if not TRegEx.IsMatch(Mac, '^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$') then
    begin
      PlayerMessage('Enter the MAC address registered with your provider.');
      Exit;
    end;
    FStalkerPortal := SUrl;
    FStalkerMAC := UpperCase(Mac);
  end;

  // Owner: pressing Connect showed the hub twice (an old copy left, a shifted
  // copy right) before the library painted. The switch lays the library out
  // while the hub is still on screen; paint it once, when it is finished.
  var Locked := HandleAllocated and Visible;
  if Locked then SendMessage(Handle, WM_SETREDRAW, 0, 0);
  try
    if rbXtream.Checked then DownloadAndParseM3U(SUrl)
    else if rbStalkerMac.Checked then BeginStalker(FStalkerPortal, FStalkerMAC)
    else if rbM3UUrl.Checked then DownloadAndParseM3U(SUrl);

    if FChannels.Count > 0 then
    begin
      RevealLibrary;
      UpdateChannelInfoPanel;
    end;
  finally
    if Locked and HandleAllocated then
    begin
      SendMessage(Handle, WM_SETREDRAW, 1, 0);
      RedrawWindow(Handle, nil, 0, RDW_ERASE or RDW_FRAME or RDW_INVALIDATE or
        RDW_ALLCHILDREN or RDW_UPDATENOW);
    end;
  end;
end;

function TFrmIPTV.KeepOpenDuringPlayback: Boolean;
begin
  var Settings := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Result := Settings.ReadBool('Network', 'KeepIPTVOpen', False);
  finally
    Settings.Free;
  end;
end;

procedure TFrmIPTV.NewPortalProfile(Sender: TObject);
begin
  if FRequest <> nil then Exit;
  var CaptionText := 'Add profile';
  var Prompt := 'Profile name';
  if PlayerIsArabic then
  begin
    CaptionText := 'إضافة ملف اتصال';
    Prompt := 'اسم ملف الاتصال';
  end;
  var Name := '';
  if not PlayerInput(CaptionText, Prompt, Name) then Exit;
  FProfileName := Trim(Name);
  edtServerUrl.Clear;
  edtUsernameOrMac.Clear;
  edtPassword.Clear;
  chkRememberPortal.Checked := True;
  ShowConnectionHub(True);
end;

procedure TFrmIPTV.ShowProfileConnectionSettings(Sender: TObject);
begin
  if FRequest = nil then ShowConnectionHub(True);
end;

procedure TFrmIPTV.ConnectSavedProfile(const ID: string);
const Kinds: array[0..4] of string = ('Xtream', 'StalkerMac', 'M3UUrl', 'LocalFile', 'Demo');
begin
  if FRequest <> nil then Exit;
  var Store := TAppSettings.Create(GetIniPath);
  try
    var Section := 'Profile_' + ID;
    if Store.SecretLocked(Section, 'ServerUrl') or Store.SecretLocked(Section, 'UsernameOrMac') or
      Store.SecretLocked(Section, 'Password') then
    begin
      PlayerMessage(Translate(LockedAccountText));
      var NewID := EditLockedProfile(Store, ID);
      if (NewID <> '') and not Store.SecretLocked('Profile_' + NewID, 'ServerUrl') then ConnectSavedProfile(NewID);
      Exit;
    end;
    var Kind := Store.ReadString(Section, 'Type', '');
    for var I := Low(Kinds) to High(Kinds) do
      if SameText(Kind, Kinds[I]) then
      begin
        // The account already loaded in this window opens straight to its
        // library: no reconnect, no hub flash (token and catalogue are kept).
        var SameKind := False;
        case I of
          0: SameKind := rbXtream.Checked;
          1: SameKind := rbStalkerMac.Checked;
          2: SameKind := rbM3UUrl.Checked;
          3: SameKind := rbLocalFile.Checked;
          4: SameKind := rbDemo.Checked;
        end;
        if (FChannels.Count > 0) and SameKind and
           SameText(Trim(edtServerUrl.Text), Trim(Store.ReadString(Section, 'ServerUrl', ''))) and
           SameText(Trim(edtUsernameOrMac.Text), Trim(Store.ReadString(Section, 'UsernameOrMac', ''))) then
        begin
          ShowConnectionHub(False);
          Break;
        end;
        // Paint the switch once: hiding the library and showing the hub in
        // several steps let a half-painted hub (grey field bars) show through.
        var Locked := HandleAllocated and Visible;
        if Locked then SendMessage(Handle, WM_SETREDRAW, 0, 0);
        try
        // Cancel old callbacks and indexes before releasing their objects,
        // including when the user reselects the same saved profile.
        ResetStalkerSource;
        // The old catalogue belongs to a different connection.
        FFeaturedChannel := nil;
        FFilteredChannels.Clear;
        FChannels.Clear;
        FLastLoadedCacheFile := '';
        RebuildCategories;
        FilterChannels;
        SelectConnectionSource(I);
        FProfileName := '';
        edtServerUrl.Text := Store.ReadString(Section, 'ServerUrl', '');
        edtUsernameOrMac.Text := Store.ReadString(Section, 'UsernameOrMac', '');
        edtPassword.Text := Store.ReadString(Section, 'Password', '');
        chkRememberPortal.Checked := True;
        ShowConnectionHub(True);
        finally
          if Locked then
          begin
            SendMessage(Handle, WM_SETREDRAW, 1, 0);
            RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_ERASE or RDW_FRAME or
              RDW_ALLCHILDREN or RDW_UPDATENOW);
          end;
        end;
        btnConnectPortalClick(nil);
        Break;
      end;
  finally
    Store.Free;
  end;
end;

type
  // The saved profiles as cards, two beside each other, and a place for a new
  // one after them. A card opens at one press; its dots hold the rest.
  TProfileBoard = class(TCustomControl)
  private
    type TCard = record
      Name, Kind: string;
      Glyph: TUiGlyph;
      Picture: TGPBitmap; // belongs to the board
      Logo: TGPImage; // does not
      Pinned, Plain: Boolean; // Plain: no dots
    end;
  private
    FCards: TArray<TCard>;
    FColumns, FActive: Integer; // FActive: the open one, -1 for none
    FIndex, FHot, FScroll: Integer;
    FHotDots, FRows: Boolean; // FRows: titles under each other, none to add
    FOnOpen, FOnDots: TNotifyEvent;
    FBuffer: TBitmap;
    function S(Value: Integer): Integer;
    function Tall: Integer;
    function Gap: Integer;
    function LastCard: Integer;
    function CardRect(Index: Integer): TRect;
    function DotsRect(const Card: TRect): TRect;
    function ContentHeight: Integer;
    function CardAt(X, Y: Integer): Integer;
    procedure ScrollTo(Value: Integer);
    procedure Fill(const Cards: TArray<TCard>);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

  // Whose source is open, what it holds, and the other saved profiles.
  TAccountPane = class(TCustomControl)
  private
    FSurface: TIPTVStudioSurface;
    FHost: TFrmIPTV;
    FStore: TAppSettings;
    FProfiles: TStringList;
    FBoard: TProfileBoard;
    FEdit, FSettings: TPlayerTextButton;
    FPin: TPageCard;
    FAuto: TPlayerCheckBox;
    FMenu: TPopupMenu;
    FTimer: TTimer;
    FBuffer: TBitmap;
    FKind, FOpen, FPicked, FHotFact, FTaken: Integer;
    FName, FHostName, FStamp, FExpires, FLines: string;
    function S(Value: Integer): Integer;
    function HeroRect: TRect;
    function FactRect(Index: Integer): TRect;
    function FactAt(X, Y: Integer): Integer;
    function Stamp: string;
    procedure Reload;
    procedure Arrange;
    procedure AskSubscription;
    procedure Leave(const Next: TProc);
    procedure Beat(Sender: TObject);
    procedure Choose(Sender: TObject);
    procedure ShowDots(Sender: TObject);
    procedure EditOpen(Sender: TObject);
    procedure EditProfile(Sender: TObject);
    procedure DeleteProfile(Sender: TObject);
    procedure OpenSettings(Sender: TObject);
    procedure AutoChanged(Sender: TObject);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor CreatePage(Surface: TIPTVStudioSurface);
    destructor Destroy; override;
  end;

  // The history, the downloads or the latest titles beside the rail.
  TLibraryPane = class(TCustomControl)
  private
    type TItem = record
      Name, Meta, Url, Head: string;
      Kind, Job: Integer; // Job: -1 for a title of the library
      Glyph: TUiGlyph;
      Done: Double; // -1: no bar
      Moment, Bytes: Int64;
      Entry: TLibraryEntry;
      Space: TRect;
    end;
    type TFact = record Words, Value: string; Glyph: TUiGlyph; end;
    type THead = record Words: string; Top: Integer; end;
  private
    FSurface: TIPTVStudioSurface;
    FHost: TFrmIPTV;
    FTool, FSerial, FBeats, FNext, FTaken, FFilter, FHotFilter: Integer;
    FHot, FGoal, FContent, FColumns, FGrab: Integer;
    FLoaded, FReading, FHotDots, FDragging: Boolean;
    FError, FStamp, FSearch: string;
    FFacts: TArray<TFact>; // what the page holds, in numbers
    FFactsTop, FPanelTop, FSort: Integer; // -1: not shown
    FHotGo, FSuggesting: Boolean;
    // The lists beside the kinds: order, rating, language.
    FDropMenu: array[0..2] of TMenuItem;
    FDropArrow: array[0..2] of TUiTween;
    FHotDrop, FLeast: Integer;
    FTongue: string; // the mark a title begins with: AR, FR...
    FTongues: TArray<string>;
    FMoreTries: Integer;
    FAsked: Integer;
    FPendingAt: UInt64; // a question on its way: the next one would call it off
    FFind: TEdit;
    FTyping: TTimer;
    FSuggest: TArray<TLibraryEntry>; // to look at while the page is empty
    FRows: TArray<TLibraryEntry>;
    FJobs: TArray<TQueueStatus>;
    FItems: TArray<TItem>;
    FHeads: TArray<THead>;
    FAmount: array[0..3] of Integer;
    FKnown: TDictionary<string,TLibraryEntry>;
    FNames: TDictionary<string,string>;
    FPicked: TItem;
    FPickedJob: TQueueStatus;
    FMenu: TPopupMenu;
    FBuffer: TBitmap;
    FGlide: TUiTween;
    FTimer, FClock: TTimer;
    function S(Value: Integer): Integer;
    function IsQueue: Boolean;
    function Mode: TLibraryMode;
    function View: TRect;
    function CardOf(Index: Integer): TRect;
    function DotsOf(const Card: TRect): TRect;
    function ThumbRect: TRect;
    function FilterRect(Kind: Integer): TRect;
    function FilterName(Kind: Integer): string;
    function SortName(Index: Integer): string;
    function DropRect(Index: Integer): TRect;
    function DropName(Index: Integer): string;
    function DropValue(Index: Integer): string;
    function Fits(const Row: TLibraryEntry): Boolean;
    procedure OpenDrop(Index: Integer);
    procedure DropClosed(Sender: TObject);
    procedure FillUp;
    procedure AskPictures;
    function FindRect: TRect;
    function FactRect(Index: Integer): TRect;
    function PanelRect: TRect;
    function GoRect: TRect;
    function Posters: Boolean;
    procedure Typed(Sender: TObject);
    procedure Search(Sender: TObject);
    procedure DropPicked(Sender: TObject);
    procedure AskSuggestions;
    procedure CreateParams(var Params: TCreateParams); override;
    function SourceName(const Scope: string): string;
    function ItemAt(const Spot: TPoint): Integer;
    procedure Beat(Sender: TObject);
    procedure Glide(Sender: TObject);
    procedure Reload;
    procedure ReadMore;
    procedure ReadQueue;
    procedure TakeRows(const Answer: TLibraryResult; More: Boolean);
    procedure Arrange;
    procedure Flow;
    procedure ScrollTo(Value: Integer; Soft: Boolean);
    procedure VisibleArt(Wanted: TList<string>);
    procedure Open(Index: Integer);
    procedure ShowMenu(Index: Integer);
    procedure MenuPicked(Sender: TObject);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor CreatePage(Surface: TIPTVStudioSurface; Tool: Integer);
    destructor Destroy; override;
  end;

  // Titles from the library as rows with their picture: history, latest and so on.
  TTitlesWindow = class(TPlayerWindow)
  private
    FBoard: TProfileBoard;
    procedure KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure Open(Sender: TObject);
    procedure More(Sender: TObject);
  public
    constructor CreateTitles(Owner: TForm; const Title, Note, Empty: string; const Cards: TArray<TProfileBoard.TCard>);
  end;

  TIPTVProfilePicker = class(TPlayerWindow)
  private
    FAuto: TPlayerCheckBox;
    FSelected: Integer;
    FStore: TAppSettings;
    FProfiles: TStrings;
    FProfileMenu: TPopupMenu;
    FBoard: TProfileBoard;
    procedure ShowProfileActions(Sender: TObject);
    procedure DeleteProfile(Sender: TObject);
    procedure EditProfile(Sender: TObject);
    procedure Choose(Sender: TObject);
  public
    constructor CreatePicker(Owner: TForm; Store: TAppSettings; Profiles: TStrings);
  end;

procedure DrawProfileFace(G: TGPGraphics; Image: TGPBitmap; const Name: string; const Badge: TRect; Radius: Integer); forward;

type
  // The face of a profile, as its card shows it.
  TIPTVProfileAvatar = class(TPlayerTextButton)
  private
    FImagePath: string;
    FImage: TGPBitmap;
    procedure SetImagePath(const Value: string);
  protected
    procedure Paint; override;
  public
    FaceName: string;
    destructor Destroy; override;
    property ImagePath: string read FImagePath write SetImagePath;
  end;

destructor TIPTVProfileAvatar.Destroy;
begin
  FImage.Free;
  inherited;
end;

procedure TIPTVProfileAvatar.SetImagePath(const Value: string);
begin
  FImagePath := Value;
  FreeAndNil(FImage);
  if FileExists(Value) then
  begin
    // A copy in memory: the file stays free to be replaced.
    var Source := TGPBitmap.Create(Value);
    try
      if (Source.GetLastStatus = Ok) and (Source.GetWidth > 0) and (Source.GetHeight > 0) then
      begin
        var Ratio: Double := Min(1.0, 256 / Min(Source.GetWidth, Source.GetHeight));
        FImage := TGPBitmap.Create(Max(1, Round(Source.GetWidth * Ratio)), Max(1, Round(Source.GetHeight * Ratio)), PixelFormat32bppPARGB);
        var G := TGPGraphics.Create(FImage);
        try
          G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
          G.DrawImage(Source, 0, 0, FImage.GetWidth, FImage.GetHeight);
        finally G.Free; end;
      end;
    finally Source.Free; end;
  end;
  Invalidate;
end;

procedure TIPTVProfileAvatar.Paint;
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_ELEVATED;
  Canvas.FillRect(ClientRect);
  var Face := ClientRect;
  var G := SmoothGraphics(Canvas.Handle);
  try
    DrawProfileFace(G, FImage, FaceName, Face, MulDiv(18, CurrentPPI, 96));
    if MouseInClient then FillRound(G, Face, 18 * CurrentPPI / 96, MakeGDIColor(clWhite, 18), 0);
  finally G.Free; end;
  if FImage <> nil then Exit;
  var Letter := Trim(FaceName);
  if Letter = '' then Letter := '?';
  DrawWords(Canvas, Copy(Letter, 1, 1).ToUpper, Face, 26, clWhite, DT_CENTER, True);
end;

type
  // The whole of a profile: its picture and name, and how it connects.
  TIPTVProfileEditor = class(TSheetWindow)
  private
    FStore: TAppSettings;
    FID, FNewID: string;
    FAvatar: TIPTVProfileAvatar;
    FName, FServer, FUser, FPassword: TEdit;
    FKind: TPlayerDropList;
    FNameCard, FKindCard, FLinkCard: TPageCard;
    FPicture, FBrowse, FRemovePicture, FSave, FCancel: TPlayerTextButton;
    FPictureFile: string;
    FPictureRemoved: Boolean;
    procedure KindChanged(Sender: TObject);
    procedure NameChanged(Sender: TObject);
    procedure ChoosePicture(Sender: TObject);
    procedure RemovePicture(Sender: TObject);
    procedure BrowseFile(Sender: TObject);
    procedure SaveClick(Sender: TObject);
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    constructor CreateEditor(Store: TAppSettings; const ID: string);
    property NewID: string read FNewID;
  end;

const
  ProfileKinds: array[0..4] of string = ('Xtream', 'StalkerMac', 'M3UUrl', 'LocalFile', 'Demo');
  ProfileKindCaptions: array[0..4] of string = ('Xtream Codes', 'Stalker / MAC',
    'M3U playlist URL', 'Local playlist', 'Playback samples');
  HeroHigh = 112;

constructor TIPTVProfileEditor.CreateEditor(Store: TAppSettings; const ID: string);
begin
  inherited CreateSheet(Application, Translate('Edit profile'), 580);
  FStore := Store;
  FID := ID;
  var Section := 'Profile_' + ID;
  FNameCard := NewCard(ugPerson, Translate('Profile name'), Translate('How it is called in the player.'));
  FKindCard := NewCard(ugPlug, Translate('Connection type'), Translate('As your provider gave it to you.'));
  FLinkCard := NewCard(ugServer, '', '');

  FAvatar := TIPTVProfileAvatar.Create(Self);
  FAvatar.Parent := FSheet;
  FAvatar.FaceName := Store.ReadString('Profiles', ID, '');
  FAvatar.ImagePath := Store.ReadString(Section, 'AvatarPath', '');
  FAvatar.Hint := Translate('Change picture');
  FAvatar.ShowHint := True;
  FAvatar.OnClick := ChoosePicture;
  FPicture := NewButton('Change picture', ChoosePicture);
  FPicture.UseGlyph(ugImageEdit);
  FRemovePicture := NewButton('Remove picture', RemovePicture);
  FRemovePicture.UseGlyph(ugDelete);
  FRemovePicture.Enabled := FileExists(FAvatar.ImagePath);

  FName := NewEdit(Store.ReadString('Profiles', ID, ''), False);
  FName.MaxLength := 64;
  FName.OnChange := NameChanged;
  FKind := NewDrop(ProfileKindCaptions);
  var KindText := Store.ReadString(Section, 'Type', 'Xtream');
  FKind.ItemIndex := 0;
  for var I := Low(ProfileKinds) to High(ProfileKinds) do
    if SameText(KindText, ProfileKinds[I]) then FKind.ItemIndex := I;
  FKind.OnChange := KindChanged;

  FServer := NewEdit(Store.ReadString(Section, 'ServerUrl', ''), True);
  FBrowse := NewButton('Browse...', BrowseFile);
  FUser := NewEdit(Store.ReadString(Section, 'UsernameOrMac', ''), True);
  FPassword := NewEdit(Store.ReadString(Section, 'Password', ''), True);
  FPassword.PasswordChar := '*';

  FSave := NewButton('Save', SaveClick);
  FSave.IsAccent := True;
  FSave.Default := True;
  FCancel := NewButton('Cancel', nil);
  FCancel.Cancel := True;
  FCancel.ModalResult := mrCancel;
  Dress([FAvatar, FPicture, FRemovePicture, FName, FKind, FServer, FBrowse, FUser, FPassword]);
  KindChanged(nil);
end;

// Only what the chosen connection needs is shown; the window follows.
function TIPTVProfileEditor.Arrange: Integer;

  procedure Show(Control: TControl; Value: Boolean);
  begin
    if (Control is TEdit) and (Control.Parent is TModernCardPanel) then Control := Control.Parent;
    Control.Visible := Value;
  end;

begin
  var Wide := FWide - 2 * SheetEdge;
  Place(FAvatar, SheetEdge + 14, 24, 84, 84);
  var Button := Max(ButtonWide(FPicture), ButtonWide(FRemovePicture));
  Place(FPicture, SheetEdge + Wide - 14 - Button, 28, Button, 34);
  Place(FRemovePicture, SheetEdge + Wide - 14 - Button, 70, Button, 34);
  var Y := 10 + HeroHigh + SheetGap;
  Place(FNameCard, SheetEdge, Y, Wide, 62);
  Place(FName, SheetEdge + Wide - 274, Y + 13, 260, 36);
  Inc(Y, 62 + SheetGap);
  Place(FKindCard, SheetEdge, Y, Wide, 62);
  Place(FKind, SheetEdge + Wide - 274, Y + 13, 260, 36);
  Inc(Y, 62 + SheetGap);

  var Kind := Max(0, FKind.ItemIndex);
  FLinkCard.Visible := Kind <> 4;
  Show(FServer, Kind <> 4);
  FBrowse.Visible := Kind = 3;
  Show(FUser, Kind in [0, 1]);
  Show(FPassword, Kind = 0);
  if Kind <> 4 then
  begin
    var High := 106;
    if Kind in [0, 1] then Inc(High, 46);
    Place(FLinkCard, SheetEdge, Y, Wide, High);
    var Row := Y + CardBody + 2;
    Place(FServer, SheetEdge + 14, Row, Wide - 28 - 126 * Ord(Kind = 3), 36);
    Place(FBrowse, SheetEdge + Wide - 130, Row, 116, 36);
    var Half := (Wide - 38) div 2;
    if Kind = 1 then Place(FUser, SheetEdge + 14, Row + 46, Wide - 28, 36)
    else Place(FUser, SheetEdge + 14, Row + 46, Half, 36);
    Place(FPassword, SheetEdge + 24 + Half, Row + 46, Half, 36);
    Inc(Y, High + SheetGap);
  end;
  Foot(Y + 4, [FSave, FCancel], []);
  Result := Y + 4 + AnswerHeight + 14;
end;

procedure TIPTVProfileEditor.DrawSheet(Canvas: TCanvas);
begin
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  var Wide := FWide - 2 * SheetEdge;
  var G := SmoothGraphics(Canvas.Handle);
  try FillRound(G, Spot(SheetEdge, 10, Wide, HeroHigh), 12 * CurrentPPI / 96, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
  finally G.Free; end;
  var Name := Trim(FName.Text);
  if Name = '' then Name := Translate('Profile name');
  var Room := Wide - 112 - 14 - Max(ButtonWide(FPicture), ButtonWide(FRemovePicture)) - 14;
  DrawWords(Canvas, Name, Spot(SheetEdge + 112, 34, Room, 32), 15, DP_COLOR_TEXT, Near, True);
  DrawWords(Canvas, FKind.Text, Spot(SheetEdge + 112, 66, Room, 24), 9, DP_COLOR_MUTED, Near);
end;

procedure TIPTVProfileEditor.NameChanged(Sender: TObject);
begin
  FAvatar.FaceName := FName.Text;
  FAvatar.Invalidate;
  FSheet.Invalidate;
end;

procedure TIPTVProfileEditor.KindChanged(Sender: TObject);
begin
  FUser.TextHint := Translate('Username');
  FPassword.TextHint := Translate('Password');
  case Max(0, FKind.ItemIndex) of
    0: FLinkCard.Tell(ugServer, Translate('Server and account'), Translate('Xtream Server URL (e.g. http://server:8080):').TrimRight([':']));
    1:
    begin
      FLinkCard.Tell(ugServer, Translate('Portal and MAC address'), Translate('Stalker Portal URL (e.g. http://server:8080/c/):').TrimRight([':']));
      FUser.TextHint := '00:1A:79:XX:XX:XX';
    end;
    2: FLinkCard.Tell(ugLink, Translate('Playlist link'), Translate('Remote M3U / M3U8 Playlist URL:').TrimRight([':']));
    3: FLinkCard.Tell(ugFolder, Translate('Playlist file'), Translate('Local playlist file'));
  end;
  if (FKind.ItemIndex in [0, 1, 2]) and (Trim(FServer.Text) = '') then FServer.Text := 'http://';
  Fit;
end;

procedure TIPTVProfileEditor.ChoosePicture(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := LocalizeFilter('Images (*.png;*.jpg;*.jpeg;*.bmp)|*.png;*.jpg;*.jpeg;*.bmp');
    Dialog.Options := Dialog.Options + [ofFileMustExist, ofPathMustExist];
    // The Windows file dialog (owner request) for choosing a picture.
    if not Dialog.Execute(Handle) then Exit;
    var Image := TGPImage.Create(Dialog.FileName);
    try
      if (Image.GetLastStatus <> Ok) or (Image.GetWidth = 0) or (Image.GetHeight = 0) then
      begin
        PlayerMessage(Translate('The selected file is not a supported image.'));
        Exit;
      end;
    finally
      Image.Free;
    end;
    FPictureFile := Dialog.FileName;
    FPictureRemoved := False;
    FAvatar.ImagePath := FPictureFile;
    FAvatar.Invalidate;
    FRemovePicture.Enabled := True;
  finally
    Dialog.Free;
  end;
end;

procedure TIPTVProfileEditor.RemovePicture(Sender: TObject);
begin
  FPictureFile := '';
  FPictureRemoved := True;
  FAvatar.ImagePath := '';
  FAvatar.Invalidate;
  FRemovePicture.Enabled := False;
end;

procedure TIPTVProfileEditor.BrowseFile(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := LocalizeFilter('Playlists (*.m3u;*.m3u8)|*.m3u;*.m3u8|All files (*.*)|*.*');
    Dialog.Options := Dialog.Options + [ofFileMustExist, ofPathMustExist];
    if Dialog.Execute(Handle) then FServer.Text := Dialog.FileName;
  finally
    Dialog.Free;
  end;
end;

procedure TIPTVProfileEditor.SaveClick(Sender: TObject);
begin
  var Kind := Max(0, FKind.ItemIndex);
  var Name := Trim(FName.Text);
  var Server := Trim(FServer.Text);
  var User := Trim(FUser.Text);
  if Name = '' then
  begin
    PlayerMessage(Translate('Enter a profile name.'));
    FName.SetFocus;
    Exit;
  end;
  if (Kind in [0, 1, 2]) and not StartsText('http://', Server) and not StartsText('https://', Server) then
  begin
    PlayerMessage(Translate('Enter an HTTP or HTTPS address.'));
    FServer.SetFocus;
    Exit;
  end;
  if (Kind = 3) and not FileExists(Server) then
  begin
    PlayerMessage(Translate('Please select a valid local .m3u / .m3u8 file.'));
    Exit;
  end;
  if (Kind = 0) and ((User = '') or (FPassword.Text = '')) then
  begin
    PlayerMessage(Translate('Please enter both Username and Password for Xtream Codes.'));
    Exit;
  end;
  if Kind = 1 then
  begin
    User := UpperCase(User);
    if not TRegEx.IsMatch(User, '^[0-9A-F]{2}(:[0-9A-F]{2}){5}$') then
    begin
      PlayerMessage(Translate('Enter the MAC address registered with your provider.'));
      FUser.SetFocus;
      Exit;
    end;
  end;
  if not (Kind in [0, 1]) then User := '';
  var Password := '';
  if Kind = 0 then Password := FPassword.Text;
  var PType := ProfileKinds[Kind];
  // Same identity rule as SavePortalProfile, so reconnecting with the edited
  // details reuses this profile instead of creating a duplicate.
  FNewID := THashSHA2.GetHashString(PType + #10 + Server + #10 + User);
  var OldSection := 'Profile_' + FID;
  var NewSection := 'Profile_' + FNewID;
  var Avatar := FStore.ReadString(OldSection, 'AvatarPath', '');
  var AvatarDir := PlayerDataPath('profile-avatars');
  if FPictureFile <> '' then
  begin
    ForceDirectories(AvatarDir);
    var Token: TGUID;
    CreateGUID(Token);
    var NewPath := TPath.Combine(AvatarDir, GUIDToString(Token) + LowerCase(ExtractFileExt(FPictureFile)));
    TFile.Copy(FPictureFile, NewPath);
    if SameText(ExtractFileDir(Avatar), AvatarDir) then System.SysUtils.DeleteFile(Avatar);
    Avatar := NewPath;
  end
  else if FPictureRemoved then
  begin
    if SameText(ExtractFileDir(Avatar), AvatarDir) then System.SysUtils.DeleteFile(Avatar);
    Avatar := '';
  end;
  if FNewID <> FID then
  begin
    FStore.DeleteKey('Profiles', FID);
    FStore.EraseSection(OldSection);
    if FStore.ReadString('Portal', 'AutoProfile', '') = FID then
      FStore.WriteString('Portal', 'AutoProfile', FNewID);
  end;
  // Typed anew here: a locked value has nothing left to keep.
  for var Ident in TArray<string>.Create('ServerUrl', 'UsernameOrMac', 'Password') do
    if FStore.SecretLocked(NewSection, Ident) then FStore.DeleteKey(NewSection, Ident);
  FStore.WriteString('Profiles', FNewID, Name);
  FStore.WriteString(NewSection, 'Type', PType);
  FStore.WriteString(NewSection, 'ServerUrl', Server);
  FStore.WriteString(NewSection, 'UsernameOrMac', User);
  FStore.WriteString(NewSection, 'Password', Password);
  if Avatar <> '' then FStore.WriteString(NewSection, 'AvatarPath', Avatar)
  else FStore.DeleteKey(NewSection, 'AvatarPath');
  ModalResult := mrOk;
end;

procedure TIPTVProfilePicker.ShowProfileActions(Sender: TObject);
begin
  if PlayerMenuJustClosed(FProfileMenu.Items) and (FProfileMenu.Items[0].Tag = FBoard.FIndex) then Exit;
  for var I := 0 to FProfileMenu.Items.Count - 1 do
    FProfileMenu.Items[I].Tag := FBoard.FIndex;
  var Dots := FBoard.DotsRect(FBoard.CardRect(FBoard.FIndex));
  ShowPlayerMenu(Self, FProfileMenu.Items, FBoard.ClientToScreen(Point(
    IfThen(PlayerIsArabic, Dots.Right, Dots.Left), Dots.Bottom + MulDiv(4, CurrentPPI, 96))),
    0, nil, PlayerIsArabic);
end;

function RemoveProfile(Store: TAppSettings; const ID: string): Boolean;
begin
  Result := PlayerConfirm(Translate('Delete profile'),
    Format(Translate('Delete the profile "%s"?'), [Store.ReadString('Profiles', ID, '')]));
  if not Result then Exit;
  Store.DeleteKey('Profiles', ID);
  Store.EraseSection('Profile_' + ID);
  if Store.ReadString('Portal', 'AutoProfile', '') = ID then Store.DeleteKey('Portal', 'AutoProfile');
end;

procedure TIPTVProfilePicker.DeleteProfile(Sender: TObject);
begin
  if RemoveProfile(FStore, FProfiles[TMenuItem(Sender).Tag]) then ModalResult := mrAbort;
end;

// The profile's identity after it was saved, or '' when it was cancelled.
function TFrmIPTV.EditLockedProfile(Store: TAppSettings; const ID: string): string;
begin
  Result := '';
  var Editor := TIPTVProfileEditor.CreateEditor(Store, ID);
  try
    Editor.PopupMode := pmExplicit;
    Editor.PopupParent := Self;
    if Editor.ShowModal = mrOk then Result := Editor.NewID;
  finally
    Editor.Free;
  end;
end;

procedure TIPTVProfilePicker.EditProfile(Sender: TObject);
begin
  var ID := FProfiles[TMenuItem(Sender).Tag];
  var Editor := TIPTVProfileEditor.CreateEditor(FStore, ID);
  try
    Editor.PopupMode := pmExplicit;
    Editor.PopupParent := Self;
    // Reload the picker so a renamed or re-keyed profile shows at once.
    if Editor.ShowModal = mrOk then ModalResult := mrAbort;
  finally
    Editor.Free;
  end;
end;

procedure TIPTVProfilePicker.Choose(Sender: TObject);
begin
  if FBoard.FIndex >= FProfiles.Count then ModalResult := mrRetry
  else
  begin
    FSelected := FBoard.FIndex;
    ModalResult := mrOk;
  end;
end;

{ TProfileBoard }

const
  ProfileCardHeight = 84;
  ProfileCardGap = 12;

constructor TProfileBoard.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  FBuffer := TBitmap.Create;
  FHot := -1;
  FColumns := 2;
  FActive := -1;
  TabStop := True;
end;

procedure TProfileBoard.Fill(const Cards: TArray<TCard>);
begin
  for var Card in FCards do Card.Picture.Free;
  FCards := Cards;
  FHot := -1;
  FHotDots := False;
  Invalidate;
end;

destructor TProfileBoard.Destroy;
begin
  for var Card in FCards do Card.Picture.Free;
  FBuffer.Free;
  inherited;
end;

function TProfileBoard.S(Value: Integer): Integer;
begin
  Result := MulDiv(Value,CurrentPPI,96);
end;

function TProfileBoard.Tall: Integer;
begin
  Result := S(IfThen(FRows,64,ProfileCardHeight));
end;

function TProfileBoard.Gap: Integer;
begin
  Result := S(IfThen(FRows,8,ProfileCardGap));
end;

function TProfileBoard.LastCard: Integer;
begin
  Result := Length(FCards)-Ord(FRows);
end;

function TProfileBoard.CardRect(Index: Integer): TRect;
begin
  var Room := ClientWidth;
  if ContentHeight>ClientHeight then Dec(Room,S(14));
  var W := (Room-(FColumns-1)*S(ProfileCardGap)) div FColumns;
  if FRows then Result := Bounds(0,Index*(Tall+Gap)-FScroll,Room,Tall)
  else Result := Bounds((Index mod FColumns)*(W+S(ProfileCardGap)),
    (Index div FColumns)*S(ProfileCardHeight+ProfileCardGap)-FScroll,W,S(ProfileCardHeight));
  if PlayerIsArabic then Result := Rect(ClientWidth-Result.Right,Result.Top,ClientWidth-Result.Left,Result.Bottom);
end;

function TProfileBoard.DotsRect(const Card: TRect): TRect;
begin
  Result := Bounds(Card.Right-S(40),Card.CenterPoint.Y-S(15),S(30),S(30));
  if PlayerIsArabic then Result := Bounds(Card.Left+S(10),Result.Top,S(30),S(30));
end;

function TProfileBoard.ContentHeight: Integer;
begin
  if FRows then Exit(Length(FCards)*(Tall+Gap)-Gap);
  Result := (Length(FCards) div FColumns)*S(ProfileCardHeight+ProfileCardGap)+S(ProfileCardHeight)-1;
end;

function TProfileBoard.CardAt(X, Y: Integer): Integer;
begin
  for Result := 0 to LastCard do if PtInRect(CardRect(Result),Point(X,Y)) then Exit;
  Result := -1;
end;

procedure TProfileBoard.ScrollTo(Value: Integer);
begin
  Value := EnsureRange(Value,0,Max(0,ContentHeight-ClientHeight));
  if Value=FScroll then Exit;
  FScroll := Value;
  Invalidate;
end;

procedure TProfileBoard.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TProfileBoard.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin
  Msg.Result := DLGC_WANTARROWS;
end;

procedure TProfileBoard.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  if FHot<>-1 then begin FHot := -1; FHotDots := False; Invalidate; end;
end;

// The picture of a profile, or a quiet colour that belongs to its name; the
// first letter is written over it by the caller.
procedure DrawProfileFace(G: TGPGraphics; Image: TGPBitmap; const Name: string; const Badge: TRect; Radius: Integer);
begin
  var Path := TGPGraphicsPath.Create;
  var Brush: TGPBrush := nil;
  try
    if Image<>nil then
    begin
      var Ratio := Max(Badge.Width/Image.GetWidth,Badge.Height/Image.GetHeight);
      var Texture := TGPTextureBrush.Create(Image,WrapModeTileFlipXY);
      Brush := Texture;
      Texture.ScaleTransform(Ratio,Ratio);
      Texture.TranslateTransform(Badge.Left+(Badge.Width-Image.GetWidth*Ratio)/2,
        Badge.Top+(Badge.Height-Image.GetHeight*Ratio)/2,MatrixOrderAppend);
    end
    else
    begin
      var Sum: Cardinal := 7;
      for var Letter in Name do Sum := (Sum*31+Ord(Letter)) and $FFFFFF;
      var Hues: TArray<TColor> := [RGB(62,110,170),RGB(52,132,122),RGB(150,98,56),RGB(122,88,158),RGB(160,78,96),RGB(86,122,72)];
      var Tone := Hues[((Sum shr 11) xor (Sum shr 5) xor Sum) mod Cardinal(Length(Hues))];
      Brush := TGPLinearGradientBrush.Create(MakeRect(Badge.Left,Badge.Top-1,Badge.Width,Badge.Height+2),
        MakeGDIColor(MixColor(Tone,clWhite,0.12)),MakeGDIColor(MixColor(Tone,clBlack,0.3)),LinearGradientModeVertical);
    end;
    RoundShape(Path,Badge,Radius,False);
    G.FillPath(Brush,Path);
  finally Brush.Free; Path.Free; end;
end;

procedure TProfileBoard.Paint;

  function Part(const Host: TRect; Near, Top, W, H: Integer): TRect;
  begin
    if PlayerIsArabic then Result := Bounds(Host.Right-Near-W,Host.Top+Top,W,H)
    else Result := Bounds(Host.Left+Near,Host.Top+Top,W,H);
  end;

begin
  FBuffer.SetSize(Max(1,ClientWidth),Max(1,ClientHeight));
  var C := FBuffer.Canvas;
  C.Font.PixelsPerInch := CurrentPPI;
  C.Brush.Style := bsSolid;
  C.Brush.Color := DP_COLOR_SURFACE;
  C.FillRect(ClientRect);
  var Edge: Cardinal := DT_LEFT;
  if PlayerIsArabic then Edge := DT_RIGHT;
  for var I := 0 to LastCard do
  begin
    var R := CardRect(I);
    if (R.Bottom<=0) or (R.Top>=ClientHeight) then Continue;
    var New := I=Length(FCards);
    var Fill := DP_COLOR_ELEVATED;
    if I=FActive then Fill := MixColor(DP_COLOR_ELEVATED,DP_COLOR_TEXT,0.09);
    if I=FHot then Fill := MixColor(Fill,DP_COLOR_TEXT,0.07);
    var Badge := Part(R,S(16),S(16),S(52),S(52));
    if FRows then Badge := Part(R,S(10),S(10),S(78),S(44));
    var From := S(IfThen(FRows,102,82));
    var Line := S(IfThen(FRows,10,19));
    var G := SmoothGraphics(C.Handle);
    try
      if New then FillRound(G,R,S(14),MakeGDIColor(Fill,IfThen(I=FHot,255,130)),0)
      else FillRound(G,R,S(14),MakeGDIColor(Fill),0);
      if New then
      begin
        FillRound(G,Badge,S(14),MakeGDIColor(DP_COLOR_TEXT,18),0);
        DrawUiGlyph(G,ugAdd,Badge.CenterPoint.X,Badge.CenterPoint.Y,S(22),
          MakeGDIColor(IfThen(I=FHot,DP_COLOR_ACCENT,DP_COLOR_TEXT)));
      end
      else if FRows then
      begin
        FillRound(G,Badge,S(9),MakeGDIColor(DP_COLOR_BG),0);
        var Logo := FCards[I].Logo;
        if (Logo<>nil) and (Logo.GetWidth>0) and (Logo.GetHeight>0) then
        begin
          var Ratio := Min((Badge.Width-S(8))/Logo.GetWidth,(Badge.Height-S(8))/Logo.GetHeight);
          G.DrawImage(Logo,Badge.CenterPoint.X-Logo.GetWidth*Ratio/2,Badge.CenterPoint.Y-Logo.GetHeight*Ratio/2,
            Logo.GetWidth*Ratio,Logo.GetHeight*Ratio);
        end
        else DrawUiGlyph(G,FCards[I].Glyph,Badge.CenterPoint.X,Badge.CenterPoint.Y,S(22),MakeGDIColor(DP_COLOR_ACCENT));
      end
      else DrawProfileFace(G,FCards[I].Picture,FCards[I].Name,Badge,S(14));
      if not New and not FCards[I].Plain then
      begin
        var Dots := DotsRect(R);
        if (I=FHot) and FHotDots then FillRound(G,Dots,S(9),MakeGDIColor(DP_COLOR_TEXT,26),0);
        DrawUiGlyph(G,ugMore,Dots.CenterPoint.X,Dots.CenterPoint.Y,S(18),
          MakeGDIColor(IfThen((I=FHot) and FHotDots,DP_COLOR_TEXT,DP_COLOR_MUTED)));
        var Kind := Part(R,S(82),S(45),S(16),S(18));
        if FCards[I].Pinned then
        begin
          var Pin := Part(R,R.Width-S(62),S(34),S(16),S(16));
          DrawUiGlyph(G,ugPin,Pin.CenterPoint.X,Pin.CenterPoint.Y,S(15),MakeGDIColor(DP_COLOR_ACCENT));
        end;
        if not FRows then DrawUiGlyph(G,FCards[I].Glyph,Kind.CenterPoint.X,Kind.CenterPoint.Y,S(15),MakeGDIColor(DP_COLOR_MUTED));
      end;
    finally G.Free; end;
    if New then
    begin
      DrawWords(C,Translate('Add profile'),Part(R,S(82),S(19),R.Width-S(96),S(24)),11,DP_COLOR_TEXT,Edge,True);
      DrawWords(C,Translate('Connect another source'),Part(R,S(82),S(44),R.Width-S(96),S(20)),9,DP_COLOR_MUTED,Edge);
      Continue;
    end;
    if not FRows and (FCards[I].Picture=nil) then
      DrawWords(C,UpperCase(Copy(FCards[I].Name,1,1)),Badge,17,clWhite,DT_CENTER,True);
    DrawWords(C,FCards[I].Name,Part(R,From,Line+Ord(FCards[I].Kind='')*S(10),R.Width-From-S(46+20*Ord(FCards[I].Pinned)),S(24)),11,DP_COLOR_TEXT,Edge,True);
    var Words := FCards[I].Kind;
    if (I=FActive) and not FRows then Words := Translate('Open now');
    DrawWords(C,Words,Part(R,From+S(IfThen(FRows,0,21)),Line+S(IfThen(FRows,23,25)),R.Width-From-S(21+46),S(20)),9,DP_COLOR_MUTED,Edge);
  end;
  if ContentHeight>ClientHeight then
  begin
    var H := Max(S(28),MulDiv(ClientHeight,ClientHeight,ContentHeight));
    var Thumb := Bounds(ClientWidth-S(5),MulDiv(ClientHeight-H,FScroll,ContentHeight-ClientHeight),S(5),H);
    if PlayerIsArabic then Thumb.SetLocation(0,Thumb.Top);
    var G := SmoothGraphics(C.Handle);
    try FillRound(G,Thumb,Thumb.Width/2,MakeGDIColor(DP_COLOR_TEXT,70),0); finally G.Free; end;
  end;
  Canvas.Draw(0,0,FBuffer);
end;

procedure TProfileBoard.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Card := CardAt(X,Y);
  var Dots := (Card>=0) and (Card<Length(FCards)) and not FCards[Card].Plain and PtInRect(DotsRect(CardRect(Card)),Point(X,Y));
  if (Card<>FHot) or (Dots<>FHotDots) then
  begin
    FHot := Card;
    FHotDots := Dots;
    Invalidate;
  end;
  Cursor := IfThen(Card=-1,crDefault,crHandPoint);
end;

procedure TProfileBoard.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Card := CardAt(X,Y);
  if Card<0 then Exit;
  FIndex := Card;
  var Saved := (Card<Length(FCards)) and not FCards[Card].Plain;
  if Saved and ((Button=mbRight) or PtInRect(DotsRect(CardRect(Card)),Point(X,Y))) then FOnDots(Self)
  else if Button=mbLeft then FOnOpen(Self);
end;

procedure TProfileBoard.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  var Next := FHot;
  if Next<0 then Next := FIndex-Ord(Key in [VK_RIGHT,VK_DOWN]);
  case Key of
    VK_RIGHT: Inc(Next,IfThen(PlayerIsArabic,-1,1));
    VK_LEFT: Dec(Next,IfThen(PlayerIsArabic,-1,1));
    VK_DOWN: Inc(Next,IfThen(FRows,1,FColumns));
    VK_UP: Dec(Next,IfThen(FRows,1,FColumns));
    VK_NEXT: Inc(Next,5);
    VK_PRIOR: Dec(Next,5);
    VK_RETURN: begin Key := 0; if FHot>=0 then FIndex := FHot; FOnOpen(Self); Exit; end;
    VK_APPS: begin Key := 0; if FHot>=0 then FIndex := FHot; if (FIndex<Length(FCards)) and not FCards[FIndex].Plain then FOnDots(Self); Exit; end;
  else Exit;
  end;
  Key := 0;
  Next := EnsureRange(Next,0,LastCard);
  FHot := Next;
  FHotDots := False;
  var R := CardRect(Next);
  if R.Top<0 then ScrollTo(FScroll+R.Top) else if R.Bottom>ClientHeight then ScrollTo(FScroll+R.Bottom-ClientHeight);
  Invalidate;
end;

function TProfileBoard.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  ScrollTo(FScroll-MulDiv(WheelDelta,Tall+Gap,120));
  Result := True;
end;

{ TTitlesWindow }

constructor TTitlesWindow.CreateTitles(Owner: TForm; const Title, Note, Empty: string;
  const Cards: TArray<TProfileBoard.TCard>);
const Wide = 640; Edge = 20;

  procedure Place(Control: TControl; X, Y, W, H: Integer);
  begin
    Control.SetBounds(MulDiv(X,CurrentPPI,96),MulDiv(Y,CurrentPPI,96),MulDiv(W,CurrentPPI,96),MulDiv(H,CurrentPPI,96));
  end;

begin
  inherited CreateNew(Owner);
  Caption := Title;
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  PopupMode := pmExplicit;
  PopupParent := Owner;
  AutoScroll := False;
  KeyPreview := True;
  OnKeyDown := KeyPressed;
  var Body := 170;
  if Length(Cards)>0 then
  begin
    var Room := MulDiv(Owner.Monitor.WorkareaRect.Height,96,Owner.CurrentPPI)-240;
    Body := EnsureRange(Length(Cards),1,EnsureRange(Room div 72,3,7))*72-8;
  end;
  ClientWidth := MulDiv(Wide,CurrentPPI,96);
  ClientHeight := MulDiv(82+Body+Edge,CurrentPPI,96);
  var Heading := THeading.Create(Self);
  Heading.Parent := Self;
  Place(Heading,Edge+2,16,Wide-2*Edge-4,50);
  Heading.Tell(Title,IfThen(Length(Cards)=0,Empty,Note));
  if Length(Cards)=0 then
  begin
    var Nothing := TPageCard.Create(Self);
    Nothing.Parent := Self;
    Place(Nothing,Edge,82,Wide-2*Edge,74);
    Nothing.Tell(ugInfo,Translate('Nothing here yet'),'');
    ClientHeight := MulDiv(82+74+Edge,CurrentPPI,96);
  end
  else
  begin
    FBoard := TProfileBoard.Create(Self);
    FBoard.FRows := True;
    FBoard.Parent := Self;
    Place(FBoard,Edge,82,Wide-2*Edge,Body);
    FBoard.FCards := Cards;
    FBoard.FOnOpen := Open;
    FBoard.FOnDots := More;
    ActiveControl := FBoard;
  end;
  var High := ClientHeight;
  ApplyPlayerAppearance(Self);
  ApplyPlayerChrome(Self);
  ClientWidth := MulDiv(Wide,CurrentPPI,96);
  if ClientHeight<High then ClientHeight := High;
end;

procedure TTitlesWindow.KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key=VK_ESCAPE then begin Key := 0; ModalResult := mrCancel; end;
end;

procedure TTitlesWindow.Open(Sender: TObject);
begin
  ModalResult := mrOk;
end;

procedure TTitlesWindow.More(Sender: TObject);
begin
  ModalResult := mrRetry;
end;

// The chosen row or -1; Dots when its other actions were asked for.
function ChooseTitle(Owner: TForm; const Title, Note, Empty: string;
  const Cards: TArray<TProfileBoard.TCard>; out Dots: Boolean): Integer;
begin
  Result := -1;
  var Window := TTitlesWindow.CreateTitles(Owner,Title,Note,Empty,Cards);
  try
    var Answer := Window.ShowModal;
    Dots := Answer=mrRetry;
    if Answer in [mrOk,mrRetry] then Result := Window.FBoard.FIndex;
  finally Window.Free; end;
end;

function ReadProfileCards(Store: TAppSettings; Profiles: TStrings): TArray<TProfileBoard.TCard>;
begin
  Result := nil;
  var AutoID := Store.ReadString('Portal','AutoProfile','');
  for var ID in Profiles do
  begin
    var Card := Default(TProfileBoard.TCard);
    var Section := 'Profile_'+ID;
    Card.Name := Store.ReadString('Profiles',ID,'');
    Card.Pinned := ID=AutoID;
    Card.Glyph := ugTV;
    var Kind := Store.ReadString(Section,'Type','');
    for var I := Low(ProfileKinds) to High(ProfileKinds) do
      if SameText(Kind,ProfileKinds[I]) then
      begin
        Card.Kind := Translate(ProfileKindCaptions[I]);
        Card.Glyph := SourceGlyphs[I];
      end;
    var Path := Store.ReadString(Section,'AvatarPath','');
    if (Path<>'') and FileExists(Path) then
    begin
      // A copy in memory: the file stays free to be changed or removed.
      var Image := TGPImage.Create(Path);
      try
        if (Image.GetLastStatus=Ok) and (Image.GetWidth>0) and (Image.GetHeight>0) then
        begin
          var Ratio := Min(1.0,192/Min(Image.GetWidth,Image.GetHeight));
          Card.Picture := TGPBitmap.Create(Max(1,Round(Image.GetWidth*Ratio)),Max(1,Round(Image.GetHeight*Ratio)),PixelFormat32bppPARGB);
          var G := TGPGraphics.Create(Card.Picture);
          try
            G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
            G.DrawImage(Image,0,0,Card.Picture.GetWidth,Card.Picture.GetHeight);
          finally G.Free; end;
        end;
      finally Image.Free; end;
    end;
    Result := Result+[Card];
  end;
end;

constructor TIPTVProfilePicker.CreatePicker(Owner: TForm; Store: TAppSettings; Profiles: TStrings);
const Wide = 640; Edge = 20;

  procedure Place(Control: TControl; X, Y, W, H: Integer);
  begin
    Control.SetBounds(MulDiv(X,CurrentPPI,96),MulDiv(Y,CurrentPPI,96),MulDiv(W,CurrentPPI,96),MulDiv(H,CurrentPPI,96));
  end;

  function Action(const Value: string; Glyph: TUiGlyph; Code: Integer; Far: Boolean; Y: Integer): TPlayerTextButton;
  begin
    Result := TPlayerTextButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := Translate(Value);
    if Glyph<>ugClose then Result.UseGlyph(Glyph);
    var W := Max(120,MulDiv(Result.NeededWidth,96,CurrentPPI)+2);
    var X := Edge;
    if Far<>PlayerIsArabic then X := Wide-Edge-W;
    Place(Result,X,Y,W,36);
    Result.ModalResult := Code;
  end;

begin
  inherited CreateNew(Owner);
  Caption := 'IPTV profiles';
  BorderStyle := bsDialog;
  Position := poOwnerFormCenter;
  PopupMode := pmExplicit;
  PopupParent := Owner;
  AutoScroll := False;
  FSelected := -1;
  FStore := Store;
  FProfiles := Profiles;
  FProfileMenu := TPopupMenu.Create(Self);
  var EditItem := TMenuItem.Create(FProfileMenu);
  EditItem.Caption := Translate('Edit profile');
  EditItem.OnClick := EditProfile;
  FProfileMenu.Items.Add(EditItem);
  var DeleteItem := TMenuItem.Create(FProfileMenu);
  DeleteItem.Caption := Translate('Delete profile');
  DeleteItem.OnClick := DeleteProfile;
  FProfileMenu.Items.Add(DeleteItem);

  var Rows := (Profiles.Count+2) div 2;
  var WorkHeight := MulDiv(Owner.Monitor.WorkareaRect.Height,96,Owner.CurrentPPI);
  var Shown := EnsureRange((WorkHeight-340) div (ProfileCardHeight+ProfileCardGap),1,Min(Rows,5));
  var BoardHeight := Shown*(ProfileCardHeight+ProfileCardGap)-ProfileCardGap;
  ClientWidth := MulDiv(Wide,CurrentPPI,96);
  ClientHeight := MulDiv(82+BoardHeight+12+66+14+36+Edge,CurrentPPI,96);

  var Heading := THeading.Create(Self);
  Heading.Parent := Self;
  Place(Heading,Edge+2,16,Wide-2*Edge-4,50);
  Heading.Tell(Translate('Choose a profile'),Translate('Each one keeps its own account and favorites.'));

  var AutoID := Store.ReadString('Portal','AutoProfile','');
  FBoard := TProfileBoard.Create(Self);
  FBoard.Parent := Self;
  Place(FBoard,Edge,82,Wide-2*Edge,BoardHeight);
  FBoard.FOnOpen := Choose;
  FBoard.FOnDots := ShowProfileActions;
  FBoard.Fill(ReadProfileCards(Store,Profiles));

  var Y := 82+BoardHeight+12;
  var Pin := TPageCard.Create(Self);
  Pin.Parent := Self;
  Place(Pin,Edge,Y,Wide-2*Edge,66);
  Pin.Tell(ugPin,Translate('Open the chosen profile automatically'),Translate('Next time it opens without asking.'));
  FAuto := TPlayerCheckBox.Create(Self);
  FAuto.Parent := Self;
  FAuto.Caption := '';
  Place(FAuto,IfThen(PlayerIsArabic,Edge+14,Wide-Edge-14-40),Y+18,40,30);
  FAuto.Checked := Profiles.IndexOf(AutoID)>=0;
  PutOnCard(FAuto);
  Pin.Switch := FAuto;

  Inc(Y,66+14);
  Action('Connection settings',ugOptions,mrIgnore,False,Y);
  Action('Cancel',ugClose,mrCancel,True,Y).Cancel := True;
  ApplyPlayerAppearance(Self);
  ApplyPlayerChrome(Self);
  ClientWidth := MulDiv(Wide,CurrentPPI,96); // the title bar works the size out anew
  ActiveControl := FBoard;
end;

function TFrmIPTV.OpenSavedProfiles(Automatic: Boolean; const SourceType: string): Boolean;
  // SourceType (e.g. 'StalkerMac') limits the choice to saved accounts of the
  // source picked in the Live TV menu.
  procedure ReadProfiles(Store: TAppSettings; Profiles: TStringList);
  begin
    Store.ReadSection('Profiles', Profiles);
    if SourceType <> '' then
      for var I := Profiles.Count - 1 downto 0 do
        if not SameText(Store.ReadString('Profile_' + Profiles[I], 'Type', ''), SourceType) then
          Profiles.Delete(I);
  end;
begin
  Result := False;
  if Automatic and (FRequest <> nil) then Exit;
  if Automatic and (SourceType = '') and (FChannels.Count > 0) then Exit;
  var Store := TAppSettings.Create(GetIniPath);
  var Profiles := TStringList.Create;
  var ID := '';
  var Action := mrNone;
  try
    ReadProfiles(Store, Profiles);
    if (SourceType <> '') and (Profiles.Count = 0) then Exit;
    Result := True;
    if Automatic then
    begin
      if Profiles.Count = 0 then Exit;
      ID := Store.ReadString('Portal', 'AutoProfile', '');
      if Profiles.IndexOf(ID) < 0 then
      begin
        ID := '';
        // From the Live TV menu only a pinned account skips the chooser.
        if (Profiles.Count = 1) and (SourceType = '') then ID := Profiles[0];
      end;
    end;
    if ID = '' then
    begin
      repeat
      ClosePlayerMenus;
      var Picker := TIPTVProfilePicker.CreatePicker(Self, Store, Profiles);
      try
        Action := Picker.ShowModal;

        if (Action = mrOk) and (Picker.FSelected >= 0) then
        begin
          ID := Profiles[Picker.FSelected];
          if Picker.FAuto.Checked then Store.WriteString('Portal', 'AutoProfile', ID)
          else Store.DeleteKey('Portal', 'AutoProfile');
        end
        else if (Action = mrCancel) and not Picker.FAuto.Checked then
          Store.DeleteKey('Portal', 'AutoProfile');
      finally
        ClosePlayerMenus;
        Picker.Free;
      end;
      if Action = mrAbort then ReadProfiles(Store, Profiles);
      until (Action <> mrAbort) or ((SourceType <> '') and (Profiles.Count = 0));
      if (SourceType <> '') and (Profiles.Count = 0) then Exit(False);
    end;
  finally
    Profiles.Free;
    Store.Free;
  end;
  if (ID = '') and not (Action in [mrRetry, mrIgnore]) then Exit;
  FPendingProfileID := ID;
  FPendingProfileAction := Action;
  // From the Live TV menu the window opens (modally) right after this call:
  // apply the choice from the timer once it is visible.
  if (FRequest = nil) and Visible then ApplyPendingProfileAction(nil)
  else
  begin
    if FPendingProfileTimer = nil then
    begin
      FPendingProfileTimer := TTimer.Create(Self);
      FPendingProfileTimer.Interval := 100;
      FPendingProfileTimer.OnTimer := ApplyPendingProfileAction;
    end;
    FPendingProfileTimer.Enabled := True;
    if FRequest <> nil then TellConnection(Translate('Profile change queued while IPTV loads.'));
  end;
end;

procedure TFrmIPTV.ApplyPendingProfileAction(Sender: TObject);
begin
  if FRequest <> nil then Exit;
  // Keep waiting (timer stays on) until the window has been shown.
  if not Visible and not FClosingForm and (Sender <> nil) then Exit;
  if Assigned(FPendingProfileTimer) then FPendingProfileTimer.Enabled := False;
  var ID := FPendingProfileID;
  var Action := FPendingProfileAction;
  FPendingProfileID := '';
  FPendingProfileAction := mrNone;
  if FClosingForm or not Visible then Exit;
  if ID <> '' then ConnectSavedProfile(ID)
  else if Action = mrRetry then NewPortalProfile(nil)
  else if Action = mrIgnore then ShowProfileConnectionSettings(nil);
end;

procedure TFrmIPTV.btnSwitchServerClick(Sender: TObject);
begin
  if not OpenPage(AccountPage) then OpenSavedProfiles(False);
end;

procedure TFrmIPTV.btnCancelHubClick(Sender: TObject);
begin
  if FChannels.Count > 0 then
    ShowConnectionHub(False)
  else
    Close;
end;

procedure TFrmIPTV.LoadDefaultStreams;
  procedure AddStream(const AName, AGroup, AUrl: string);
  var
    Ch: TIPTVChannel;
  begin
    Ch := TIPTVChannel.Create;
    Ch.Name := AName;
    Ch.Group := AGroup;
    Ch.StreamUrl := AUrl;
    Ch.IsFavorite := False;
    FChannels.Add(Ch);
  end;
begin
  for var Sample in Samples do AddStream(Sample.Name, 'Playback samples', Sample.Address);
  if FileExists(ExtractFilePath(ParamStr(0)) + 'sample.mp4') then
    AddStream('Local video sample', 'Playback samples', ExtractFilePath(ParamStr(0)) + 'sample.mp4');
end;


function ChannelFromCatalogItem(const Item: TIPTVCatalogItem): TIPTVChannel;
begin
  Result := TIPTVChannel.Create;
  Result.Name := Item.Name;
  Result.Group := Item.Group;
  Result.StreamUrl := Item.StreamURL;
  Result.MediaKind := Item.MediaKind;
  Result.ProviderID := Item.ProviderID;
  Result.ProviderCategoryID := Item.CategoryID;
  Result.SeriesKey:=Item.SeriesKey; Result.ContainerExtension:=Item.ContainerExtension;
  Result.SeasonNumber:=Item.SeasonNumber; Result.EpisodeNumber:=Item.EpisodeNumber;
  Result.ProviderTMDBID:=Item.TMDBID; Result.ProviderYear:=Item.Year;
  Result.LogoUrl := Item.Artwork;
  Result.ArtworkPrimary := Item.Artwork;
  Result.TvgId := Item.TvgID;
  Result.Rating := Item.Rating;
  Result.RatingSource := Item.RatingSource;
  Result.Synopsis := Item.Synopsis;
  Result.ArtworkCandidates := Item.ArtworkCandidates;
  Result.Capabilities := Item.Capabilities;
  Result.PlaybackOptions := Copy(Item.PlaybackOptions);
  ClassifyMediaKind(Result);
end;

procedure ParseCatalog(const AContent: string; Channels: TObjectList<TIPTVChannel>;
  out GuideURL: string; const Base: string = '');
begin
  ReadTypedPlaylist(AContent, GuideURL,
    procedure(Item: TIPTVCatalogItem)
    begin
      Channels.Add(ChannelFromCatalogItem(Item));
    end,Base);
end;

function TFrmIPTV.CurrentSourceKey: string;
begin
  if FStalkerSourceStamp<>'' then Result:=FStalkerSourceStamp
  else Result:=ScopedPlaylistKey(FLastM3USource,FXtreamTyped);
  if (Result<>'') and (Result<>FAccountBoundScope) then
  begin
    var Account:='';
    if FStalkerPortal<>'' then Account:=IPTVProviderAccountIdentity(FStalkerPortal,FStalkerMAC)
    else if FXtreamTyped then Account:=IPTVProviderAccountIdentity(FLastM3USource);
    FAccountBindingFailed:=(Account<>'') and not BindIPTVConnectionAccount(Result,Account);
    if not FAccountBindingFailed then FAccountBoundScope:=Result
    else FCoreStatus:='The provider account connection budget could not be verified. Reopen this source.';
  end
  else FAccountBindingFailed:=False;
end;

function TFrmIPTV.RefreshChannelPolicy: Boolean;
begin
  var Scope := CurrentSourceKey;
  Result := FPolicyScope<>Scope;
  if Result or not Assigned(FChannelPolicy) then
  begin
    FreeAndNil(FChannelPolicy);
    FPolicyScope := Scope;
    FChannelPolicy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
    Result := True;
  end
  else Result := FChannelPolicy.Refresh;
  if Result then FPolicyDirty := True;
end;

function TFrmIPTV.ChannelCategoryKey(Channel: TIPTVChannel): string;
begin
  Result := '';
  if Channel=nil then Exit;
  if Channel.Indexed then Exit(Channel.LibraryEntry.CategoryKey);
  var ID := Channel.ProviderCategoryID;
  if (ID='') and not StartsStr('xtream/',Channel.ProviderID) and
    not StartsStr('itv/',Channel.ProviderID) and not StartsStr('vod/',Channel.ProviderID) and
    not StartsStr('series/',Channel.ProviderID) and not StartsStr('radio/',Channel.ProviderID) then ID := Channel.Group;
  if ID<>'' then Result := ClassifyMediaKind(Channel)+#0+ID;
end;

function TFrmIPTV.ChannelPermitted(Channel: TIPTVChannel): Boolean;
begin
  if Channel=nil then Exit(False);
  // Without any limit no name of a category has to be made for each title.
  if (FChannelPolicy=nil) or FChannelPolicy.MayAccessCached('') then Exit(True);
  Result := FChannelPolicy.MayAccessCached(ChannelCategoryKey(Channel));
end;

function TFrmIPTV.PermitPolicyCategory(const Scope,Category:string):Boolean;
begin
  if Scope=CurrentSourceKey then
  begin
    if FAccountBindingFailed then Exit(False);
    RefreshChannelPolicy; Exit(FChannelPolicy.MayAccessCached(Category));
  end;
  var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
  try Result := Policy.MayAccess(Category); finally Policy.Free; end;
end;

function TFrmIPTV.LibrarySourceKey:string;
begin Result := CurrentSourceKey; end;

function TFrmIPTV.EntryOfChannel(Ch:TIPTVChannel):TLibraryEntry;
begin
  Result := Default(TLibraryEntry); Result.SourceKey := FIndexScope; Result.ItemKey := Ch.FavoriteKey;
  Result.ProviderID := Ch.ProviderID; Result.CategoryKey := ChannelCategoryKey(Ch);
  Result.Kind := ClassifyMediaKind(Ch); Result.Title := Copy(Ch.Name,1,1024); Result.Group := Copy(Ch.Group,1,512);
  Result.AddedUTC := Ch.Capabilities.AddedUTC; Result.Radio := Ch.Capabilities.Radio;
  Result.Artwork:=Ch.ArtworkPrimary; Result.ArtworkCandidates:=Copy(Ch.ArtworkCandidates);
  Result.TvgID:=Ch.TvgId; Result.Rating:=Ch.Rating; Result.QualityRank:=Ch.QualityRank;
  Result.Synopsis:=Ch.Synopsis; Result.RatingSource:=Ch.RatingSource;
  Result.ContainerExtension:=Ch.ContainerExtension; Result.Capabilities:=Ch.Capabilities;
  Result.PlaybackOptions:=Copy(Ch.PlaybackOptions);
  Result.SeasonNumber := -1; Result.EpisodeNumber := -1;
  Result.TMDBID:=Ch.ProviderTMDBID; Result.Year:=Ch.ProviderYear;
  if Ch.Metadata.ID>0 then Result.TMDBID:=Ch.Metadata.ID;
  if Ch.Metadata.Year>0 then Result.Year:=Ch.Metadata.Year;
  if Ch.SeriesKey<>'' then Result.SeriesKey:=THashSHA2.GetHashString(FIndexScope+#0+Ch.SeriesKey);
  if Ch.SeasonNumber>=0 then Result.SeasonNumber:=Ch.SeasonNumber;
  if Ch.EpisodeNumber>0 then Result.EpisodeNumber:=Ch.EpisodeNumber;
  if (Result.SeriesKey<>'') and (Result.SeasonNumber>=0) and (Result.EpisodeNumber>0) then Result.Kind:='Episode';
  if ContainsText(Result.ProviderID,'://') or ContainsText(Result.ProviderID,'password=') or ContainsText(Result.ProviderID,'token=') then
    Result.ProviderID:='opaque/'+THashSHA2.GetHashString(Result.ProviderID);
end;

procedure TFrmIPTV.DropGathered;
begin
  FSavePos := 0; FSaveAgain := False;
  if FSaveTimer<>nil then FSaveTimer.Enabled := False;
  if (FSaveRows=nil) or (FSaveRows.Count=0) then Exit;
  FSaveRows.Clear; FSaveItems.Clear;
  FSavedRows.Clear; // they were not written after all
end;

procedure TFrmIPTV.SaveTick(Sender: TObject);
begin
  FSaveTimer.Enabled := False;
  if not FClosingForm then PersistLibraryIndex(False);
end;

// Whole: now and to the end. Otherwise a few milliseconds at a time, so the
// window answers while tens of thousands of titles are gathered.
procedure TFrmIPTV.PersistLibraryIndex(Whole: Boolean);
begin
  if (FIndexScope='') or (FChannels=nil) or (FChannels.Count=0) or (FLibrarySyncToken<>nil) then begin DropGathered; Exit; end;
  if FIndexedScope=FIndexScope then
  begin
    var Complete:=Length(FIndexedCategories)>0;
    for var Category in FIndexedCategories do
      if (Category.Kind<>'Episode') and not Category.Complete then Complete:=False;
    // Never demote an authoritative full snapshot with an old compatibility preview.
    if Complete then begin DropGathered; Exit; end;
  end;
  if FSavedRows=nil then FSavedRows := TDictionary<string,Integer>.Create;
  if FSaveRows=nil then begin FSaveRows := TList<TLibraryEntry>.Create; FSaveItems := TList<TIPTVCatalogItem>.Create; end;
  if FSavedScope<>FIndexScope then begin DropGathered; FSavedRows.Clear; FSavedScope := FIndexScope; end;
  if Whole then FSavePos := 0;
  var List := FSaveRows;
  var Locators := FSaveItems;
  var Began := TStopwatch.StartNew;
  try
    // The compatibility view is bounded. Full catalogs use SyncLibrarySource.
    while FSavePos<FChannels.Count do
    begin
      if not Whole and (FSavePos and 15=0) and (Began.ElapsedMilliseconds>=6) then
      begin
        if FSaveTimer=nil then
        begin FSaveTimer := TTimer.Create(Self); FSaveTimer.Enabled := False; FSaveTimer.Interval := 15; FSaveTimer.OnTimer := SaveTick; end;
        FSaveTimer.Enabled := True;
        Exit;
      end;
      var Ch := FChannels[FSavePos]; Inc(FSavePos);
      if (Ch.FavoriteKey='') or (List.Count>=50000) then Continue;
      var Row := EntryOfChannel(Ch);
      // Only what is new or has changed: a page more must not write it all again.
      var Mark := THashBobJenkins.GetHashValue(Row.Title+#0+Row.Artwork+#0+Row.Group+#0+Ch.StreamUrl+#0+
        FloatToStr(Row.Rating)+#0+IntToStr(Row.TMDBID)+#0+IntToStr(Length(Row.Synopsis)));
      var Known: Integer;
      if FSavedRows.TryGetValue(Row.ItemKey,Known) and (Known=Mark) then Continue;
      FSavedRows.AddOrSetValue(Row.ItemKey,Mark);
      List.Add(Row);
      var Item := Default(TIPTVCatalogItem); Item.StreamURL := Ch.StreamUrl; Item.PlaybackOptions := Ch.PlaybackOptions;
      Locators.Add(Item);
    end;
    FSavePos := 0;
    if FSaveTimer<>nil then FSaveTimer.Enabled := FSaveAgain and not Whole;
    FSaveAgain := False;
    if List.Count=0 then Exit;
    var Rows := List.ToArray; var Items := Locators.ToArray;
    List.Clear; Locators.Clear;
    var Scope := FIndexScope; var Portal := FStalkerPortal; var MAC := FStalkerMAC;
    var Alive: TFunc<Boolean> := FLogoWindowAlive;
    var Work:=ScheduleIPTVTask('library-save:'+Scope+':'+TGUID.NewGuid.ToString,tpBackground,
      procedure(const Cancel:IIPTVCancelToken)
      begin
       try
        var DB := IPTVLibraryDB.TLibraryDatabase.Create(function:Boolean begin Result := Cancel.Cancelled; end);
        try
          var Offset:=0;
          while Offset<Length(Rows) do
          begin
            var Batch := Copy(Rows,Offset,250);
            // Tens of thousands of channels were written again at every start,
            // and all else had to wait: the same rows are left as they are.
            var Text := TStringBuilder.Create;
            var Digest := '';
            try
              for var I := 0 to High(Batch) do
                Text.Append(Batch[I].ItemKey).Append(#0).Append(Batch[I].Title).Append(#0).Append(Batch[I].Group).Append(#0)
                  .Append(Batch[I].CategoryKey).Append(#0).Append(Batch[I].Artwork).Append(#0).Append(Batch[I].Rating.ToString)
                  .Append(#0).Append(Batch[I].TMDBID).Append(#0).Append(Length(Batch[I].Synopsis)).Append(#0)
                  .Append(Items[Offset+I].StreamURL).Append(#10);
              Digest := THashSHA2.GetHashString(Text.ToString);
            finally Text.Free; end;
            var MarkKey := 'kept_rows:'+Scope+':'+Batch[0].ItemKey;
            var Stored: TLibraryEntry;
            if (DB.GetMeta(MarkKey)<>Digest) or not DB.FindItem(Scope,Batch[High(Batch)].ItemKey,'default',Stored) then
            begin
              DB.SaveBatch(Scope,Batch);
              StoreLibraryLocators(DB,Scope,Batch,Copy(Items,Offset,Length(Batch)),Portal,MAC);
              DB.SetMeta(MarkKey,Digest);
              Sleep(20); // whoever else wants to write gets a turn
            end;
            Inc(Offset,Length(Batch));
          end;
        finally DB.Free; end;
       except
        TThread.Queue(nil,TThreadProcedure(procedure
        begin if Alive() then FSavedRows.Clear; if Alive() then FCoreStatus:=IPTVText('The visible catalog was not saved. Retry a complete source synchronization after the current update.',
          'لم يُحفظ الكتالوج الظاهر. أعد مزامنة المصدر كاملة بعد انتهاء التحديث الحالي.'); end));
       end;
      end);
    if Work=nil then FSavedRows.Clear;
    if Work=nil then FCoreStatus:=IPTVText('Library saving is waiting for a free background slot. Synchronize the source when ready.',
      'حفظ المكتبة يحتاج مكانًا في طابور الخلفية. زامن المصدر عند انتهاء المهام.');
  except DropGathered; raise; end;
end;

procedure TFrmIPTV.QueryCachedLibrary(const Scopes:TArray<string>;const Search:string;
  Mode:TLibraryMode;const OnResult:TProc<TLibraryResult>;Offset:Integer);
begin
  if not Assigned(OnResult) then Exit;
  Inc(FLibraryQuerySerial); var Serial:=FLibraryQuerySerial;
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Generation:=FPreviewGeneration; var IniPath:=GetIniPath;
  if FCoreProfile='' then
    try FCoreProfile:=IPTVActiveProfile; except FCoreProfile:='default'; end;
  var Profile:=FCoreProfile;
  var Prefix:='library-query:'+UIntToStr(NativeUInt(Self))+':'; CancelIPTVTasks(Prefix);
  var Token:=ScheduleIPTVTask(Prefix+UIntToStr(Serial),tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Answer:=Default(TLibraryResult); Answer.PartialCoverage:=True;
      try
        var Ini:=TAppSettings.Create(IniPath);
        try Answer:=TLibraryIndex.QueryPage(Scopes,Search,Mode,Ini,150,nil,Profile,Offset,
          function:Boolean begin Result:=Cancel.Cancelled; end);
        finally Ini.Free; end;
      except Answer.ErrorText:='Library search is temporarily unavailable.'; end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if Alive() and (Generation=FPreviewGeneration) and (Serial=FLibraryQuerySerial) then OnResult(Answer);
      end));
    end);
  if Token=nil then
  begin
    var Answer:=Default(TLibraryResult); Answer.PartialCoverage:=True;
    Answer.ErrorText:='Background queue is busy. Try again after the current import.';
    OnResult(Answer);
  end;
end;

function TFrmIPTV.PlayIndexedItem(const Entry:TLibraryEntry):Boolean;
begin
  Result := False;
  if Entry.SourceKey<>CurrentSourceKey then Exit; // re-open the authorized source first
  RefreshChannelPolicy;
  for var Ch in FChannels do
    if (Ch.FavoriteKey=Entry.ItemKey) and ChannelPermitted(Ch) then
    begin PlayChannel(Ch); Exit(True); end;
end;

procedure TFrmIPTV.LoadMoreRadio;
begin
  if FRadioPending or (FStalkerPortal='') or (FStalkerMAC='') or (FRadioNextPage<1) then Exit;
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Generation := FPreviewGeneration;
  var Page := FRadioNextPage; FRadioPending := True;
  LoadStalkerPage(FStalkerPortal,FStalkerMAC,'radio','*','Radio',Page,
    function:Boolean begin Result := Alive() and (Generation=FPreviewGeneration); end,
    procedure(Content:string; Success:Boolean; Rows,Total,RequestedPage:Integer)
    begin
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Generation<>FPreviewGeneration) then Exit;
        FRadioPending := False;
        if not Success then Exit;
        var Titles := TObjectList<TIPTVChannel>.Create(True);
        try
          var Guide:string; ParseCatalog(Content,Titles,Guide);
          var Before := FChannels.Count;
          MergeStalkerTitles(Titles);
          if (Rows=0) or (FChannels.Count=Before) or (Page>=2048) then FRadioNextPage := 0
          else Inc(FRadioNextPage);
          if (Total>=0) then
          begin
            var Loaded := 0;
            for var C in FChannels do if C.Capabilities.Radio and StartsStr('radio/',C.ProviderID) then Inc(Loaded);
            if Loaded>=Total then FRadioNextPage := 0;
          end;
          RebuildCategories; FilterChannels;
        finally Titles.Free; end;
      end));
    end);
end;

function TFrmIPTV.ExportCurrentCollection(const Path:string):Boolean;
begin
  Result:=False;
  if FCoreProfile='' then FCoreProfile:=IPTVActiveProfile;
  if not FlushIPTVUserState(1500) then Exit;
  var Kind:='M3UUrl';
  if FStalkerPortal<>'' then Kind:='StalkerMac'
  else if FXtreamTyped then Kind:='Xtream'
  else if not IsHTTPReference(FLastM3USource) then Kind:='LocalFile';
  Result:=ExportIndexedSourceCollection(CurrentSourceKey,FCoreProfile,Kind,Path);
end;

function TFrmIPTV.ImportCurrentCollection(const Path:string;ApplyPositions:Boolean):Boolean;
begin
  Result:=False;
  if FCoreProfile='' then FCoreProfile:=IPTVActiveProfile;
  if not FlushIPTVUserState(1500) then Exit;
  Result:=ImportIndexedSourceCollection(CurrentSourceKey,FCoreProfile,Path,ApplyPositions);
  if Result then begin LoadFavorites; RebuildCategories; FilterChannels; end;
end;

function TFrmIPTV.OfflineQueue:IOfflineQueue;
begin Result := FOfflineQueue; end;

function TFrmIPTV.QueueSelection(const Directory:string; Authorized:Boolean):string;
begin
  Result := '';
  var Ch := SelectedChannel;
  if not Authorized or (Ch=nil) or (Ch.FavoriteKey='') or FCatalogPreview or
     (ClassifyMediaKind(Ch)<>'Movies / VOD') or not IsHTTPReference(Ch.StreamUrl) or
     not TRegEx.IsMatch(Ch.StreamUrl,'\.(?:mp4|mkv|ts|m3u8)(?:[?#]|$)',[roIgnoreCase]) then Exit;
  var Job := Default(TOfflineJob); Job.SourceKey := CurrentSourceKey; Job.ItemKey := Ch.FavoriteKey;
  Job.Directory := Directory; Job.Title := Copy(Ch.Name,1,512); Job.Kind := omMovie; Job.Authorized := True;
  Job.PlaybackOptions:=Copy(Ch.PlaybackOptions);
  Job.ContainerExtension:=LowerCase(ExtractFileExt(Ch.StreamUrl.Split(['?','#'],2)[0]));
  var URL := Ch.StreamUrl;
  var Scope := Job.SourceKey; var Category := ChannelCategoryKey(Ch);
  var Generation:=FPreviewGeneration; var Profile:=IPTVActiveProfile;
  if Job.ContainerExtension='.m3u8' then
  begin
    var Container:=PlayerChooseSubtitle(['MPEG-TS segments (.ts)','Fragmented MP4 segments (.mp4)'],
      IPTVText('HLS archive container','حاوية أرشيف HLS'));
    if Container<0 then Exit;
    if Container=0 then Job.ContainerExtension:='ts' else Job.ContainerExtension:='mp4';
  end;
  if (Generation<>FPreviewGeneration) or (Profile<>IPTVActiveProfile) or
    not PermitPolicyCategory(Scope,Category) then Exit;
  Result := FOfflineQueue.Enqueue(Job,function:string
  begin
    Result := '';
    var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
    try if Policy.MayAccess(Category) then Result := URL; finally Policy.Free; end;
  end,DownloadPolicyGuard(Scope,Category));
end;

procedure TFrmIPTV.DownloadSelection(const Directory:string; Authorized:Boolean;
  const Pause:TFunc<Boolean>; const OnResult:TProc<TOfflineResult,string>);
begin
  if not Assigned(OnResult) then Exit;
  var Ch := SelectedChannel;
  if not Authorized or (Ch=nil) or (Ch.FavoriteKey='') or FCatalogPreview or (ClassifyMediaKind(Ch)<>'Movies / VOD') or
     not IsHTTPReference(Ch.StreamUrl) or not TRegEx.IsMatch(Ch.StreamUrl,'\.(?:mp4|mkv|ts|m3u8)(?:[?#]|$)',[roIgnoreCase]) then
  begin OnResult(odDenied,''); Exit; end;
  var Job := Default(TOfflineJob); Job.SourceKey := CurrentSourceKey; Job.ItemKey := Ch.FavoriteKey;
  Job.Directory := Directory; Job.Title := Copy(Ch.Name,1,512); Job.Kind := omMovie; Job.Authorized := Authorized;
  Job.PlaybackOptions:=Copy(Ch.PlaybackOptions);
  Job.ContainerExtension:=LowerCase(ExtractFileExt(Ch.StreamUrl.Split(['?','#'],2)[0]));
  var Scope := Job.SourceKey; var Category := ChannelCategoryKey(Ch);
  var URL := Ch.StreamUrl; var Alive: TFunc<Boolean> := FLogoWindowAlive; var Generation := FPreviewGeneration;
  var Profile:=IPTVActiveProfile;
  if Job.ContainerExtension='.m3u8' then
  begin
    var Container:=PlayerChooseSubtitle(['MPEG-TS segments (.ts)','Fragmented MP4 segments (.mp4)'],
      IPTVText('HLS archive container','حاوية أرشيف HLS'));
    if Container<0 then begin OnResult(odDenied,'');Exit;end;
    if Container=0 then Job.ContainerExtension:='ts' else Job.ContainerExtension:='mp4';
  end;
  if (Generation<>FPreviewGeneration) or (Profile<>IPTVActiveProfile) or
    not PermitPolicyCategory(Scope,Category) then begin OnResult(odDenied,''); Exit; end;
  var MayContinue := DownloadPolicyGuard(Scope,Category);
  var Task := ScheduleIPTVTask('download-direct:'+Scope+':'+Job.ItemKey+':'+TGUID.NewGuid.ToString,tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Destination:string;
      var Outcome := DownloadOfflineMedia(Job,function:string
      begin
        Result := '';
        var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
        try if Policy.MayAccess(Category) then Result := URL; finally Policy.Free; end;
      end,
        function:Boolean
        begin
          Result := Cancel.Cancelled or not Alive() or (Generation<>FPreviewGeneration) or
            not MayContinue() or (Assigned(Pause) and Pause());
        end,Destination);
      TThread.Queue(nil,TThreadProcedure(procedure
      begin if Alive() then OnResult(Outcome,Destination); end));
    end);
  if Task=nil then OnResult(odBusy,'');
end;

procedure TFrmIPTV.RequestSelectedMetadata(Channel:TIPTVChannel);
begin
  if (Channel=nil) or (Channel.FavoriteKey='') or FMetadataPending or (Channel.Metadata.ID>0) or
    (GetTickCount64<Channel.MetadataAfter) then Exit;
  var Kind := ClassifyMediaKind(Channel); if Kind='Live TV' then Exit;
  var Token := GetEnvironmentVariable('VLC_IPTV_TMDB_READ_TOKEN');
  var Language := GetEnvironmentVariable('VLC_IPTV_TMDB_LANGUAGE');
  var Store := TAppSettings.Create(GetIniPath);
  try
    if not Store.ReadBool('Metadata','Enabled',GetEnvironmentVariable('VLC_IPTV_TMDB_ENABLED')='1') then Exit;
    Language := Store.ReadString('Metadata','Language',Language);
    var ProtectedToken := Store.ReadString('Metadata','ProtectedToken','');
    if ProtectedToken<>'' then
    begin
      Token := '';
      try Token := TEncoding.UTF8.GetString(ProtectIPTVData(TNetEncoding.Base64.DecodeStringToBytes(ProtectedToken),False,16384));
      except Token := ''; end;
    end;
  finally Store.Free; end;
  if Token='' then Exit;
  // Match only an explicit title/year pair. No ambiguous title-only guesses.
  var M := TRegEx.Match(Channel.Name,'^(.+?)\s*[\(\[]((?:19|20)[0-9]{2})[\)\]]\s*$');
  var Query := Default(TMetadataQuery); Query.Kind := mkMovie;
  if Kind='Series' then Query.Kind := mkSeries;
  if M.Success then begin Query.Title:=Trim(M.Groups[1].Value); Query.Year:=StrToIntDef(M.Groups[2].Value,0); end;
  Query.Language := Language;
  var Key := Channel.FavoriteKey; var Alive: TFunc<Boolean> := FLogoWindowAlive; var Generation := FPreviewGeneration;
  var MetadataSerial := FMetadataSerial;
  FMetadataPending := True; Channel.MetadataAfter := GetTickCount64+300000;
  var Work:=ScheduleIPTVTask('metadata:'+Key+':'+TGUID.NewGuid.ToString,tpBackground,
  procedure(const Cancel:IIPTVCancelToken)
  begin
    var Details:TMetadataSnapshot; var OK := False;
    try
      Query.TMDBID:=TLibraryIndex.MetadataMatch(Key,Kind);
      if not Cancel.Cancelled and ((Query.TMDBID>0) or ((Query.Title<>'') and (Query.Year>0))) then
        OK:=ResolveMetadata(Query,Token,Details);
    except end;
    Token:='';
    TThread.Queue(nil,TThreadProcedure(procedure
    begin
      if not Alive() or (Generation<>FPreviewGeneration) or (MetadataSerial<>FMetadataSerial) then Exit;
      FMetadataPending := False;
      if not OK then Exit;
      var Targets:=FChannels.ToArray;
      if FFilteredChannels.Virtual then Targets:=Targets+FFilteredChannels.ToArray;
      if Assigned(FFlyoutChannels) and FFlyoutChannels.Virtual then Targets:=Targets+FFlyoutChannels.ToArray;
      for var Ch in Targets do if Ch.FavoriteKey=Key then
      begin
        Ch.Metadata := Details;
        if Ch.Synopsis='' then Ch.Synopsis := Details.Overview;
        if (Ch.Rating<=0) and Details.HasRating then begin Ch.Rating := Details.Rating; Ch.RatingSource := 'TMDB'; end;
        if (Ch.LogoUrl='') and TRegEx.IsMatch(Details.PosterPath,'^/[A-Za-z0-9._-]+$') then
        begin
          Ch.LogoUrl := 'https://image.tmdb.org/t/p/w342'+Details.PosterPath;
          Ch.ArtworkPrimary := Ch.LogoUrl; Ch.ArtworkCandidates := [Ch.LogoUrl];
        end;
        if Ch.Indexed then
        begin
          Ch.LibraryEntry.Artwork:=Ch.ArtworkPrimary; Ch.LibraryEntry.ArtworkCandidates:=Copy(Ch.ArtworkCandidates);
          Ch.LibraryEntry.Synopsis:=Ch.Synopsis; Ch.LibraryEntry.Rating:=Ch.Rating;
          Ch.LibraryEntry.RatingSource:=Ch.RatingSource;
        end;
      end;
      UpdateChannelInfoPanel; ScheduleArtwork;
      if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
    end));
  end);
  if Work=nil then FMetadataPending:=False;
end;

procedure TFrmIPTV.ApplyPolicyChange;
begin
  Inc(FLibraryQuerySerial);
  if Assigned(FrmMain) then FrmMain.EnforceIPTVPolicy;
  FPolicyDirty := False;
  Inc(FMoviePlayIntent); Inc(FStalkerDetailIntent);
  if Assigned(FStudioSurface) then
    if FStudioSurface.FPageTool>=0 then RefreshPage // it asks what may be shown again
    else FStudioSurface.CloseSeriesPane;
  // The category flyout stays open; its timer drops rows the policy hides.
  if Assigned(FChannelFlyout) then
    if FFlyoutCategoryMode then FFlyoutCatSig := '' else CloseChannelFlyout(nil);
  RebuildCategories;
  FilterChannels;
end;

function TFrmIPTV.SetPolicyPIN(const OldPIN, NewPIN: string): Boolean;
begin
  RefreshChannelPolicy;
  Result := FChannelPolicy.SetPIN(OldPIN,NewPIN);
  if Result then
  begin
    if Assigned(FOfflineQueue) then FOfflineQueue.PauseScope(CurrentSourceKey);
    ApplyPolicyChange;
  end;
end;

function TFrmIPTV.UnlockPolicy(const PIN: string): Boolean;
begin
  RefreshChannelPolicy;
  Result := FChannelPolicy.Unlock(PIN);
  if Result then ApplyPolicyChange;
end;

procedure TFrmIPTV.RelockPolicy;
begin
  RefreshChannelPolicy; FChannelPolicy.Relock;
  if Assigned(FOfflineQueue) then FOfflineQueue.PauseScope(CurrentSourceKey);
  ApplyPolicyChange;
end;

function TFrmIPTV.SetCategoryPolicy(const Kind, CategoryID, PIN: string;
  Hidden, Value: Boolean): Boolean;
begin
  Result := False;
  if (CategoryID='') or (CategoryID='*') or
     not ((Kind='Live TV') or (Kind='Movies / VOD') or (Kind='Series')) then Exit;
  RefreshChannelPolicy;
  if Hidden then Result := FChannelPolicy.SetHidden(Kind+#0+CategoryID,Value,PIN)
  else Result := FChannelPolicy.SetRestricted(Kind+#0+CategoryID,Value,PIN);
  if Result then ApplyPolicyChange;
end;

function TFrmIPTV.PlayArchiveForSelection(StartUTC,EndUTC:Int64;
  ServerOffsetMinutes:Integer; LegacyXtream:Boolean): Boolean;
begin
  Result := False;
  var Ch := SelectedChannel;
  if (Ch=nil) or not Assigned(FrmMain) or FCatalogPreview or Ch.Capabilities.Radio or
     (ClassifyMediaKind(Ch)<>'Live TV') then Exit;
  if FStalkerPortal<>'' then Exit(OpenStalkerArchive(StartUTC,EndUTC));
  if FXtreamTyped then Exit(OpenXtreamArchive(StartUTC,EndUTC,ServerOffsetMinutes,LegacyXtream));
  var URL:string;
  var Utc := DateTimeToUnix(Now,False);
  Result := BuildM3UArchiveURL(Ch.StreamUrl,Ch.Capabilities,
    StartUTC,EndUTC,Utc,URL);
  if not Result or not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Ch)) then begin Result := False; Exit; end;
  var Options := TStringList.Create;
  try
    Options.Add(':network-caching=1500');
    for var Option in Ch.PlaybackOptions do Options.Add(Option);
    FrmMain.WatchPlaylistStream(URL,Ch.Name,Options,'',CurrentSourceKey,ChannelCategoryKey(Ch),True);
  finally Options.Free; end;
end;

procedure TFrmIPTV.ResetSourceData;
begin
  ThawHomeSwap(nil);
  if FArchiveTask<>nil then FArchiveTask.Cancel;
  Inc(FArchiveSerial);
  Inc(FLibraryQuerySerial); Inc(FLibraryOpenSerial); Inc(FGuideParseSerial);
  FRadioOnly := False; FRequestedGuideID := '';
  FPendingLibraryEntry := Default(TLibraryEntry);
  FIndexedResolvePending := False;
  if Assigned(FPendingLibraryTimer) then FPendingLibraryTimer.Enabled := False;
  if Assigned(FOfflineQueue) then
    for var PendingDownload in FOfflineQueue.Snapshot do FOfflineQueue.Pause(PendingDownload.ID);
  PersistLibraryIndex; FIndexScope := '';
  FCachePreparing := False;
  FHealthBusy := False; FMetadataPending := False; FRadioPending := False; FRadioNextPage := 1;
  FreeAndNil(FChannelPolicy); FPolicyScope := '';
  FGuideURL := ''; FLoadingGuide := False;
  if Assigned(FGuide) then FGuide.Clear;
  if Assigned(FProviderGuide) then FProviderGuide.Clear;
  if Assigned(FProviderGuideRequests) then FProviderGuideRequests.Clear;
  if Assigned(FProviderGuideEmpty) then FProviderGuideEmpty.Clear;
  FProviderGuidePending := '';
  FStalkerSearchText := '';
  if Assigned(FStalkerSearchTimer) then FStalkerSearchTimer.Enabled := False;
end;

procedure TFrmIPTV.RetireCatalog;
begin
  Inc(FMoviePlayIntent); Inc(FStalkerDetailIntent);
  if Assigned(FStudioSurface) and (FStudioSurface.FPageTool<0) then FStudioSurface.CloseSeriesPane;
  if Assigned(FChannelFlyout) then CloseChannelFlyout(nil);
  FFeaturedChannel := nil;
  FFilteredChannels.Clear;
  lstChannels.Count := 0;
  if Assigned(FArtworkRendered) then FArtworkRendered.Clear;
  FStalkerTitleIDs.Clear;
  FChannels.Clear;
  FSectionGroups.Clear; FCategories.Clear;
  lstCategories.Items.Clear;
  if Assigned(FVisibleCategories) then FVisibleCategories.Items.Clear;
  FCatalogFavorites := 0; FCatalogLive := 0; FCatalogMovies := 0; FCatalogSeries := 0;
  if Assigned(FStudioSurface) then FStudioSurface.CatalogChanged;
  FLastLoadedCacheFile := '';
  FCachedCatalog := '';
end;

procedure TFrmIPTV.CommitStalkerSearch(Sender: TObject);
begin
  FStalkerSearchTimer.Enabled := False;
  if FClosingForm or (FStalkerPortal='') or not (FSection in [2,3]) then Exit;
  FStalkerSearchText := Copy(Trim(edtSearch.Text),1,256);
  FilterChannels;
  RequestSelectedStalkerPage(False);
end;

procedure TFrmIPTV.RequestProviderGuide(Channel: TIPTVChannel; FullSchedule: Boolean);
begin
  // One guide request runs at a time; one that never answered must not block
  // the TV Guide button for the rest of the session.
  if (FProviderGuidePending<>'') and (GetTickCount64-FProviderGuidePendingSince>15000) then
    FProviderGuidePending := '';
  if (Channel=nil) or Channel.Capabilities.Radio or (Channel.ProviderID='') or
     (FProviderGuidePending<>'') or not Assigned(FProviderGuide) then Exit;
  if not ((FXtreamTyped and StartsStr('xtream/live/',Channel.ProviderID)) or
    ((FStalkerPortal<>'') and StartsStr('itv/',Channel.ProviderID))) then Exit;
  var UtcNow := TTimeZone.Local.ToUniversalTime(Now);
  if not FullSchedule then
  begin
    var Current := FGuide.GetCurrentProgram(Channel.TvgId,UtcNow);
    if (Channel.TvgId<>'') and Current.HasProgram then Exit;
    Current := FProviderGuide.GetCurrentProgram(Channel.ProviderID,UtcNow);
    if Current.HasProgram then Exit;
  end;
  var ID := Channel.ProviderID;
  var GuideID:=Channel.TvgId; if GuideID='' then GuideID:=ID;
  var Scope:=CurrentSourceKey;
  var Due:UInt64;
  if not FullSchedule and FProviderGuideRequests.TryGetValue(ID,Due) and (Due>GetTickCount64) then Exit;
  if FProviderGuideRequests.Count>=128 then
  begin FProviderGuideRequests.Clear; FProviderGuide.Clear; end;
  FProviderGuideRequests.AddOrSetValue(ID,GetTickCount64+15000);
  FProviderGuidePending := ID;
  FProviderGuidePendingSince := GetTickCount64;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Generation := FPreviewGeneration;
  LoadProviderGuide(FLastM3USource,FStalkerPortal,FStalkerMAC,ID,FullSchedule,
    procedure(Items:TArray<TProgramme>; Success:Boolean)
    begin
      if not Alive() then Exit;
      if Generation<>FPreviewGeneration then
      begin
        // A stale answer must still release the single in-flight slot, or every
        // later TV Guide request is refused silently.
        if FProviderGuidePending = ID then FProviderGuidePending := '';
        Exit;
      end;
      FProviderGuidePending := '';
      // Remember channels the provider answered with an empty guide, so the
      // TV Guide button answers at once instead of a slow full-schedule fetch.
      if Success and (Length(Items)=0) then FProviderGuideEmpty.AddOrSetValue(ID,GetTickCount64)
      else if Length(Items)>0 then FProviderGuideEmpty.Remove(ID);
      if Success and (Length(Items)>0) then
      begin
        FProviderGuide.ReplaceChannel(ID,Items);
        ScheduleIPTVTask('provider-guide-save:'+Scope+':'+ID+':'+TGUID.NewGuid.ToString,tpBackground,
          procedure(const Cancel:IIPTVCancelToken)
          begin
            var Store:=TEPGStore.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
            try Store.StoreChannel(Scope,'provider',GuideID,Items,0); finally Store.Free; end;
          end);
      end;
      if not Success then FProviderGuideRequests.AddOrSetValue(ID,GetTickCount64+30000);
      CompleteGuideRequest(ID,FullSchedule,Success);
      if (FRequestedGuideID<>'') and (FRequestedGuideID<>ID) then
      begin
        var PendingChannel := SelectedChannel;
        if (PendingChannel<>nil) and (PendingChannel.ProviderID=FRequestedGuideID) then
          RequestProviderGuide(PendingChannel,True)
        else FRequestedGuideID := '';
      end;
      if Visible then
      begin
        UpdateChannelInfoPanel;
        if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
      end;
    end);
end;

procedure TFrmIPTV.ResetStalkerSource;
begin
  ResetSourceData;
  RetireCatalog;
  FXtreamTyped := False; FXtreamLoaded := []; FXtreamPending := [];
  ResetArtworkSource;
  if Assigned(FCancelStalkerCatalog) then FCancelStalkerCatalog();
  Inc(FPreviewGeneration);
  Inc(FMoviePlayIntent);
  Inc(FStalkerDetailIntent);
  FStalkerPortal := '';
  FStalkerMAC := '';
  FStalkerSourceStamp := '';
  FStalkerPendingKey := '';
  FPortalMovieTotal := 0;
  FPortalSeriesTotal := 0;
  FLoadedStalkerCats.Clear;
  FStalkerCatIDs.Clear;
  FStalkerNextPage.Clear;
  FStalkerPageRows.Clear;
  FStalkerPageTotals.Clear;
  FStalkerEmptyPages.Clear;
  FStalkerPageStates.Clear;
  FStalkerPageBackoff.Clear;
  FStalkerPageIDs.Clear;
  FStalkerPageOrder.Clear;
  FStalkerTitleIDs.Clear;
  if Assigned(FStalkerRetryTimer) then FStalkerRetryTimer.Enabled := False;
  if Assigned(FArtworkRendered) then FArtworkRendered.Clear;
end;

procedure TFrmIPTV.InstallCatalogSnapshot(var Incoming: TObjectList<TIPTVChannel>);
var Keep, NewIDs: TDictionary<string,Boolean>; Ch: TIPTVChannel;
begin
  // Called on the UI thread after validating the source generation. Preserve
  // objects in current-source VOD/series windows when Live finishes or refreshes.
  Keep := TDictionary<string,Boolean>.Create;
  NewIDs := TDictionary<string,Boolean>.Create;
  try
    if (FStalkerPortal <> '') and (FStalkerMAC <> '') then
      for var Order in FStalkerPageOrder.Values do
        for var ID in Order do Keep.AddOrSetValue(ID,True);
    for Ch in Incoming do
      if Ch.ProviderID <> '' then NewIDs.AddOrSetValue(Ch.ProviderID,True);
    for var I := FChannels.Count-1 downto 0 do
    begin
      Ch := FChannels[I];
      var Known: TIPTVChannel;
      if Keep.ContainsKey(Ch.ProviderID) and not NewIDs.ContainsKey(Ch.ProviderID) and
         FStalkerTitleIDs.TryGetValue(Ch.ProviderID,Known) and (Known=Ch) then
      begin
        Incoming.Add(FChannels.Extract(Ch));
        NewIDs.AddOrSetValue(Ch.ProviderID,True);
      end;
    end;
    CloseChannelFlyout(nil);
    if Assigned(FStudioSurface) and (FStudioSurface.FPageTool<0) then FStudioSurface.CloseSeriesPane;
    FFilteredChannels.Clear;
    FFeaturedChannel := nil;
    if Assigned(FArtworkRendered) then FArtworkRendered.Clear;
    FStalkerTitleIDs.Clear;
    FChannels.Free;
    FChannels := Incoming;
    Incoming := nil;
    FArtworkSuspended := False;
    if (FStalkerPortal <> '') and (FStalkerMAC <> '') then
      for Ch in FChannels do
        if Ch.ProviderID <> '' then FStalkerTitleIDs.AddOrSetValue(Ch.ProviderID,Ch);
  finally
    NewIDs.Free;
    Keep.Free;
  end;
end;

procedure TFrmIPTV.SetStalkerPageMembership(const Key: string;
  Titles: TObjectList<TIPTVChannel>; Replace: Boolean);
var IDs: TDictionary<string,Boolean>; Order: TList<string>;
begin
  if not FStalkerPageIDs.TryGetValue(Key,IDs) then
  begin
    IDs := TDictionary<string,Boolean>.Create;
    FStalkerPageIDs.Add(Key,IDs);
  end;
  if not FStalkerPageOrder.TryGetValue(Key,Order) then
  begin
    Order := TList<string>.Create;
    FStalkerPageOrder.Add(Key,Order);
  end;
  if Replace then begin IDs.Clear; Order.Clear; end;
  for var Ch in Titles do
    if (Ch.ProviderID <> '') and not IDs.ContainsKey(Ch.ProviderID) then
    begin
      IDs.Add(Ch.ProviderID,True);
      Order.Add(Ch.ProviderID);
    end;
end;

procedure TFrmIPTV.ServicePendingStalkerPage;
begin
  if FClosingForm or (FStalkerPendingKey='') then Exit;
  var Key := FStalkerPendingKey;
  var WantNext := FStalkerPendingNext;
  FStalkerPendingKey := '';
  if Key=ActiveStalkerPageKey then RequestSelectedStalkerPage(WantNext);
end;

procedure TFrmIPTV.TraceStalkerView(const Key: string);
var Order: TList<string>; Loaded, Total, NextPage: Integer;
    State: TStalkerPageState; IDs: TStringBuilder;
begin
  if not Assigned(FStalkerViewTrace) and not Assigned(FMeasureLog) then Exit;
  Loaded := 0;
  if FStalkerPageOrder.TryGetValue(Key,Order) then Loaded := Order.Count;
  Total := -1;
  if not FStalkerPageTotals.TryGetValue(Key,Total) then Total := -1;
  NextPage := 1;
  if not FStalkerNextPage.TryGetValue(Key,NextPage) then NextPage := 1;
  State := spsIdle;
  FStalkerPageStates.TryGetValue(Key,State);
  MeasureView(Key,Total,NextPage);
  if not Assigned(FStalkerViewTrace) or (FStalkerViewTrace.Count>=5001) then Exit;
  IDs := TStringBuilder.Create;
  try
    // Bounded QA trace only; hash at most the first 42 IDs in visible order.
    // No title, URL, credentials, command or account identifier is persisted.
    for var I := 0 to Min(41,FFilteredChannels.Count-1) do
    begin
      if I>0 then IDs.Append(#10);
      IDs.Append(FFilteredChannels[I].ProviderID);
    end;
    FStalkerViewTrace.Add(Format('%d,%d,%s,%s,%s,%d,%d,%d,%d,%d,%s',
      [GetTickCount64,FPreviewGeneration,IfThen(FSection=2,'vod','series'),
       IfThen((Key='vod'+#9) or (Key='series'+#9),'all','category'),
       THashSHA2.GetHashString(Key),Ord(State),Loaded,FFilteredChannels.Count,
       Total,NextPage,THashSHA2.GetHashString(IDs.ToString)]));
  finally IDs.Free; end;
end;

procedure TFrmIPTV.ParseM3UContent(const AContent: string);
begin
  var Incoming := TObjectList<TIPTVChannel>.Create(True);
  try
    ParseCatalog(AContent, Incoming, FGuideURL,FLastM3USource);
    InstallCatalogSnapshot(Incoming);
  finally Incoming.Free; end;
  LoadFavorites;
  RebuildCategories;
  FilterChannels;
end;

procedure TFrmIPTV.ParseM3UFile(const AFileName: string);
var
  S: TStringList;
begin
  if not FileExists(AFileName) then Exit;
  if FRequest<>nil then Exit;
  ResetSourceData;
  RetireCatalog;
  ResetArtworkSource;
  FXtreamTyped := False;
  FXtreamLoaded := []; FXtreamPending := [];
  if Assigned(FCancelStalkerCatalog) then FCancelStalkerCatalog();
  FPortalMovieTotal := 0;
  FPortalSeriesTotal := 0;
  if Assigned(FStalkerCatIDs) then FStalkerCatIDs.Clear;
  if Assigned(FLoadedStalkerCats) then FLoadedStalkerCats.Clear;
  if Assigned(FStalkerNextPage) then FStalkerNextPage.Clear;
  if Assigned(FStalkerPageRows) then FStalkerPageRows.Clear;
  if Assigned(FStalkerPageTotals) then FStalkerPageTotals.Clear;
  if Assigned(FStalkerEmptyPages) then FStalkerEmptyPages.Clear;
  if Assigned(FStalkerPageStates) then FStalkerPageStates.Clear;
  if Assigned(FStalkerPageBackoff) then FStalkerPageBackoff.Clear;
  if Assigned(FStalkerPageIDs) then FStalkerPageIDs.Clear;
  FStalkerPageOrder.Clear;
  FStalkerTitleIDs.Clear;
  FStalkerSourceStamp := '';
  FStalkerPendingKey := '';
  if Assigned(FStalkerRetryTimer) then FStalkerRetryTimer.Enabled := False;
  Inc(FPreviewGeneration);
  FStalkerPortal := '';
  FStalkerMAC := '';
  S := TStringList.Create;
  try
    S.LoadFromFile(AFileName, TEncoding.UTF8);
    FLastM3USource := ExpandFileName(AFileName);
    ParseM3UContent(S.Text);
  finally
    S.Free;
  end;
end;

type
  TCatalogBlob = record
    Size: DWORD;
    Data: PByte;
  end;

function CryptProtectData(var Input: TCatalogBlob; Description: PWideChar;
  Entropy, Reserved, Prompt: Pointer; Flags: DWORD; var Output: TCatalogBlob): BOOL;
  stdcall; external 'crypt32.dll';
function CryptUnprotectData(var Input: TCatalogBlob; Description, Entropy,
  Reserved, Prompt: Pointer; Flags: DWORD; var Output: TCatalogBlob): BOOL;
  stdcall; external 'crypt32.dll';

function TransformCatalog(const Bytes: TBytes; Protect: Boolean): TBytes;
begin
  Result := nil;
  if Length(Bytes) = 0 then Exit;
  var Input: TCatalogBlob;
  var Output: TCatalogBlob := Default(TCatalogBlob);
  Input.Size := Length(Bytes);
  Input.Data := @Bytes[0];
  var Success: BOOL;
  if Protect then
    Success := CryptProtectData(Input, nil, nil, nil, nil, 1, Output)
  else
    Success := CryptUnprotectData(Input, nil, nil, nil, nil, 1, Output);
  if not Success then Exit;
  try
    SetLength(Result, Output.Size);
    if Output.Size > 0 then Move(Output.Data^, Result[0], Output.Size);
  finally
    LocalFree(HLOCAL(Output.Data));
  end;
end;

procedure SaveCatalogCache(const FileName, Content: string);
begin
  if FileName = '' then Exit;
  TThread.CreateAnonymousThread(
    procedure
    begin
      try
        var Payload := TEncoding.UTF8.GetBytes(Content);
        if Length(Payload) > 32 * 1024 * 1024 then Exit;
        var Header := 'VLC-CATALOG-1' + #10 + ExtractFileName(FileName) + #10 +
          THashSHA2.GetHashString(Content) + #10;
        var Bytes := TransformCatalog(TEncoding.UTF8.GetBytes(Header) + Payload, True);
        if Length(Bytes) = 0 then Exit;
        var CacheDirectory := ExtractFileDir(FileName);
        TDirectory.CreateDirectory(CacheDirectory);
        var Expiration := TTimeZone.Local.ToUniversalTime(Now) - 7;
        for var OldFile in TDirectory.GetFiles(CacheDirectory, '*.cache') do
          try
            if (OldFile <> FileName) and (TFile.GetLastWriteTimeUtc(OldFile) < Expiration) then
              Winapi.Windows.DeleteFile(PChar(OldFile));
          except
            // Another window may have replaced this entry.
          end;
        var TempFile := FileName + '.' + TPath.GetRandomFileName;
        try
          TFile.WriteAllBytes(TempFile, Bytes);
          if MoveFileEx(PChar(TempFile), PChar(FileName),
            MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
            TrimCatalogCache(CacheDirectory, '*.cache', FileName, 64 * 1024 * 1024);
        finally
          Winapi.Windows.DeleteFile(PChar(TempFile));
        end;
      except
        // A failed cache write does not affect the current catalog.
      end;
    end).Start;
end;

procedure TFrmIPTV.LoadCatalogCache(const SourceKey: string);
begin
  FCatalogCacheFile := '';
  FCachedCatalog := '';
  if not chkRememberPortal.Checked then Exit;
  try
    FCatalogCacheFile := TPath.Combine(IPTVCacheDirectory('iptv-catalog'),
      THashSHA2.GetHashString(SourceKey) + '.cache');
    if (FChannels.Count > 0) and SameText(FLastLoadedCacheFile, FCatalogCacheFile) then
    begin
      FCachedCatalog := '#LOADED#';
      FLastM3USource := FRequestURL;
      ShowConnectionHub(False);
      Exit;
    end;
    if not pnlWelcomeHub.Visible or not TFile.Exists(FCatalogCacheFile) then Exit;
    if TFile.GetLastWriteTimeUtc(FCatalogCacheFile) <
       TTimeZone.Local.ToUniversalTime(Now) - 7 then Exit;
    var CacheFile := FCatalogCacheFile;
    var CatalogBase := FRequestURL;
    var Generation := FPreviewGeneration;
    var WindowAlive: TFunc<Boolean> := FLogoWindowAlive;
    var Worker := TThread.CreateAnonymousThread(
      procedure
      begin
        var Channels := TObjectList<TIPTVChannel>.Create(True);
        var GuideURL: string;
        var Content: string;
        {$IFDEF QA_HOOK}var QAT0 := GetTickCount64; var QAT1: UInt64 := 0; var QAT2: UInt64 := 0;{$ENDIF}
        try
          if TFile.GetSize(CacheFile) > 33 * 1024 * 1024 then
            raise EConvertError.Create('Catalog cache exceeds limit');
          Content := TEncoding.UTF8.GetString(
            TransformCatalog(TFile.ReadAllBytes(CacheFile), False));
          if StartsStr('VLC-CATALOG-', Content) then
          begin
            var Prefix := 'VLC-CATALOG-1' + #10 + ExtractFileName(CacheFile) + #10;
            var Digest := Copy(Content, Length(Prefix) + 1, 64);
            if not StartsStr(Prefix + Digest + #10, Content) then
              raise EConvertError.Create('Invalid catalog manifest');
            Delete(Content, 1, Length(Prefix) + 65);
            if Digest <> THashSHA2.GetHashString(Content) then
              raise EConvertError.Create('Invalid catalog digest');
          end;
          {$IFDEF QA_HOOK}QAT1 := GetTickCount64;{$ENDIF}
          if Content <> '' then ParseCatalog(Content, Channels, GuideURL,CatalogBase);
          {$IFDEF QA_HOOK}QAT2 := GetTickCount64;{$ENDIF}
          if Channels.Count > 0 then
            try TFile.SetLastAccessTimeUtc(CacheFile,TTimeZone.Local.ToUniversalTime(Now)); except end;
        except
          Channels.Clear;
        end;
        TThread.Queue(nil,
          TThreadProcedure(procedure
          begin
            try
              if not WindowAlive() or (Generation<>FPreviewGeneration) then Exit;
              FCachePreparing := False;
              if Channels.Count = 0 then
              begin
                // Unreadable cache in cache-only mode: fall back to the network.
                if FCacheOnlyConnect then
                begin
                  FCacheOnlyConnect := False;
                  FForceCatalogReload := True;
                  BeginStalker(FStalkerPortal, FStalkerMAC);
                end;
                Exit;
              end;
              var WasHub := pnlWelcomeHub.Visible or FHubHiddenForCache;
              FHubHiddenForCache := False;
              {$IFDEF QA_HOOK}var QA0 := GetTickCount64;{$ENDIF}
              InstallCatalogSnapshot(Channels);
              {$IFDEF QA_HOOK}var QA1 := GetTickCount64;{$ENDIF}
              FGuideURL := GuideURL;
              FCachedCatalog := Content;
              FLastLoadedCacheFile := CacheFile;
              FLastM3USource := FRequestURL;
              LoadFavorites;
              {$IFDEF QA_HOOK}var QA2 := GetTickCount64;{$ENDIF}
              RebuildCategories;
              {$IFDEF QA_HOOK}var QA3 := GetTickCount64;{$ENDIF}
              FilterChannels;
              KeepLiveTotal;
              {$IFDEF QA_HOOK}var QA4 := GetTickCount64;{$ENDIF}
              RevealLibrary;
              if FCacheOnlyConnect then
              begin
                FCacheOnlyConnect := False;
                FCachedCatalog := '';
                SetConnecting(False);
                btnConnectPortal.Enabled := True;
                btnConnectPortal.Caption := Translate('Connect');
                btnRefresh.Enabled := True;
                if WasHub then SavePortalProfile;
              end;
              // Movies/series start now, not after a long live download.
              if (FStalkerPortal <> '') and SameText(FRequestURL, FStalkerPortal) then
              begin
                UpdateChannelInfoPanel;
                StartStalkerOnDemand;
              end;
              {$IFDEF QA_HOOK}QAWheelLog := QAWheelLog + Format(' read=%d parse=%d queue=%d', [QAT1-QAT0, QAT2-QAT1, QA0-QAT2]) + Format(' install=%d fav=%d cats=%d filter=%d hub=%d total_since_start=%d',
                [QA1-QA0, QA2-QA1, QA3-QA2, QA4-QA3, GetTickCount64-QA4, GetTickCount64-QAT0]);{$ENDIF}
            finally
              Channels.Free;
            end;
          end));
      end);
    FCachePreparing := True;
    Worker.Start;
  except
    FCachedCatalog := '';
  end;
end;

procedure TFrmIPTV.BeginStalker(const Portal, MAC: string);
begin
  FXtreamTyped := False;
  FXtreamLoaded := [];
  FXtreamPending := [];
  if FRequest <> nil then Exit;
  if not StartsText('http://', Portal) and not StartsText('https://', Portal) then
  begin
    PlayerMessage('Enter an HTTP or HTTPS portal address.');
    Exit;
  end;
  FRequestURL := Portal;
  if Assigned(FCancelStalkerCatalog) then FCancelStalkerCatalog();
  FPortalMovieTotal := 0;
  FPortalSeriesTotal := 0;
  var SourceStamp := THashSHA2.GetHashString(Portal+#0+MAC);
  if SourceStamp<>FStalkerSourceStamp then
  begin
    ResetSourceData;
    RetireCatalog;
    ResetArtworkSource;
  end;
  FCachePreparing := False;
  if (SourceStamp<>FStalkerSourceStamp) and Assigned(FStalkerCatIDs) then FStalkerCatIDs.Clear;
  if Assigned(FLoadedStalkerCats) then FLoadedStalkerCats.Clear;
  if Assigned(FStalkerNextPage) then FStalkerNextPage.Clear;
  if Assigned(FStalkerPageRows) then FStalkerPageRows.Clear;
  if Assigned(FStalkerPageTotals) then FStalkerPageTotals.Clear;
  if Assigned(FStalkerEmptyPages) then FStalkerEmptyPages.Clear;
  if Assigned(FStalkerPageStates) then FStalkerPageStates.Clear;
  if Assigned(FStalkerPageBackoff) then FStalkerPageBackoff.Clear;
  if Assigned(FStalkerPageIDs) then FStalkerPageIDs.Clear;
  if SourceStamp <> FStalkerSourceStamp then
  begin
    FStalkerPageOrder.Clear;
    FStalkerTitleIDs.Clear;
  end;
  FStalkerSourceStamp := SourceStamp;
  FStalkerPendingKey := '';
  if Assigned(FStalkerRetryTimer) then FStalkerRetryTimer.Enabled := False;
  Inc(FPreviewGeneration);
  FProviderGuidePending := ''; FHealthBusy := False; FMetadataPending := False; FRadioPending := False; FRadioNextPage := 1;
  FCatalogPreview := False;
  FKeepPreviewChannels := False;
  FLastDownloadTimings := '';
  RestoreStalkerCounts(Portal,MAC);
  SetConnecting(True);
  LoadCatalogCache('stalker-itv-v2:' + Portal + ':' + MAC);
  // A saved library is being read in the background: open the library view
  // now (loading cards) instead of holding the connect card for seconds.
  FHubHiddenForCache := FCachePreparing and pnlWelcomeHub.Visible;
  if FHubHiddenForCache then
  begin
    BeginOpening;
    lblChannelCount.Show;
    FResultBadge.Hide;
    FResultUnit.Hide;
    lblChannelCount.Caption := Translate('Loading...');
    LayoutResultCount;
  end;
  // A recent cached live list is used as is: the full live download takes
  // minutes on large portals and would hold a provider worker on every open.
  // Reload forces it.
  var CacheFresh := False;
  var CacheLoaded := FCachedCatalog = '#LOADED#';
  try
    CacheFresh := (FCachePreparing or CacheLoaded) and not FForceCatalogReload and (FCatalogCacheFile <> '') and
      (TFile.GetLastWriteTimeUtc(FCatalogCacheFile) > TTimeZone.Local.ToUniversalTime(Now) - 6/24);
  except
    CacheFresh := False;
  end;
  FForceCatalogReload := False;
  FCacheOnlyConnect := CacheFresh;
  if CacheFresh then
  begin
    ApplyStalkerDeviceProfile(Portal,MAC);
    CancelStalkerCatalogDownloads;
    if CacheLoaded then
    begin
      // The same live list is already installed in this window.
      FCacheOnlyConnect := False;
      FCachedCatalog := '';
      SetConnecting(False);
      btnConnectPortal.Enabled := True;
      btnConnectPortal.Caption := Translate('Connect');
      btnRefresh.Enabled := True;
      UpdateChannelInfoPanel;
      StartStalkerOnDemand;
      Exit;
    end;
    btnConnectPortal.Enabled := False;
    btnConnectPortal.Caption := Translate('Connecting...');
    btnRefresh.Enabled := False;
    Exit;
  end;
  var Preview: TProc<string> := nil;
  if (FCachedCatalog = '') and not FCachePreparing and pnlWelcomeHub.Visible then
  begin
    var Generation := FPreviewGeneration;
    var WindowAlive: TFunc<Boolean> := FLogoWindowAlive;
    Preview :=
      procedure(Content: string)
      begin
        var Batch := Content;
        TThread.Queue(nil, TThreadProcedure(
          procedure
          begin
            if not WindowAlive() then Exit;
            if (Generation <> FPreviewGeneration) or (FRequest = nil) or
               (not FCatalogPreview and not pnlWelcomeHub.Visible) then Exit;
            FCatalogPreview := True;
            ParseM3UContent(Batch);
            if FChannels.Count > 0 then
            begin
              RevealLibrary;
              StartStalkerOnDemand;
            end;
          end));
      end;
  end;
  ApplyStalkerDeviceProfile(Portal,MAC);
  // One catalog load at a time: an older one (previous window or reconnect)
  // would otherwise keep a shared provider worker busy for minutes.
  CancelStalkerCatalogDownloads;
  FRequest := DownloadStalker(Portal, MAC, '', Preview);
  if FCachedCatalog = '' then
  begin
    lblChannelCount.Show;
    FResultBadge.Hide;
    FResultUnit.Hide;
    lblChannelCount.Caption := Translate('Connecting...');
    LayoutResultCount;
  end;
  btnConnectPortal.Enabled := False;
  btnConnectPortal.Caption := Translate('Connecting...');
  btnRefresh.Enabled := False;
  FRequestTimer.Enabled := True;
end;

procedure TFrmIPTV.DownloadAndParseM3U(const AUrl: string; Refresh: Boolean);
begin
  if FRequest <> nil then Exit;
  if not StartsText('http://', AUrl) and not StartsText('https://', AUrl) then
  begin
    PlayerMessage('Enter an HTTP or HTTPS playlist address.');
    Exit;
  end;
  if not FLoadingGuide then
  begin
    if (FStalkerSourceStamp<>'') or (FLastM3USource<>AUrl) then
    begin
      ResetSourceData;
      RetireCatalog;
    end;
    FCachePreparing := False;
    FXtreamTyped := False;
    FXtreamRefresh := Refresh;
    FXtreamLoaded := [];
    FXtreamPending := [];
    ResetArtworkSource;
    if Assigned(FCancelStalkerCatalog) then FCancelStalkerCatalog();
  FPortalMovieTotal := 0;
  FPortalSeriesTotal := 0;
  if Assigned(FStalkerCatIDs) then FStalkerCatIDs.Clear;
  if Assigned(FLoadedStalkerCats) then FLoadedStalkerCats.Clear;
  if Assigned(FStalkerNextPage) then FStalkerNextPage.Clear;
  if Assigned(FStalkerPageRows) then FStalkerPageRows.Clear;
  if Assigned(FStalkerPageTotals) then FStalkerPageTotals.Clear;
  if Assigned(FStalkerEmptyPages) then FStalkerEmptyPages.Clear;
  if Assigned(FStalkerPageStates) then FStalkerPageStates.Clear;
  if Assigned(FStalkerPageBackoff) then FStalkerPageBackoff.Clear;
  if Assigned(FStalkerPageIDs) then FStalkerPageIDs.Clear;
  FStalkerPageOrder.Clear;
  FStalkerTitleIDs.Clear;
  FStalkerSourceStamp := '';
  FStalkerPendingKey := '';
  if Assigned(FStalkerRetryTimer) then FStalkerRetryTimer.Enabled := False;
    Inc(FPreviewGeneration);
    FProviderGuidePending := ''; FHealthBusy := False;
    FStalkerPortal := '';
    FStalkerMAC := '';
  end;
  FRequestURL := AUrl;
  FRequest := DownloadPlaylist(AUrl, Refresh);
  SetConnecting(True);
  FCatalogCacheFile := '';
  FCachedCatalog := '';
  if not FLoadingGuide then LoadCatalogCache('playlist:' + AUrl);
  if FCachedCatalog = '' then
  begin
    lblChannelCount.Show;
    FResultBadge.Hide;
    FResultUnit.Hide;
    lblChannelCount.Caption := Translate('Loading...');
    LayoutResultCount;
  end;
  btnConnectPortal.Enabled := False;
  btnConnectPortal.Caption := Translate('Connecting...');
  btnRefresh.Enabled := False;
  FRequestTimer.Enabled := True;
end;

function TFrmIPTV.StalkerCountCaption(const Kind, Group, Caption: string; Loaded: Integer): string;
var ProviderKind, Category: string; N: Integer;
begin
  if FIndexedAvailable and (FIndexedScope=CurrentSourceKey) then
    Exit(IndexedCountCaption(Kind,Group,Caption));
  Result := Caption;
  if Assigned(FChannelPolicy) and FChannelPolicy.HasLimits then Exit;
  if (FStalkerPortal='') or (FStalkerMAC='') or
     ((Kind<>'Movies / VOD') and (Kind<>'Series')) then
  begin
    if Loaded>=0 then Result := Format('%s (%d)',[Caption,Loaded]);
    Exit;
  end;
  ProviderKind := IfThen(Kind='Series','series','vod');
  Category := '';
  if (Group<>'') and not FStalkerCatIDs.TryGetValue(Kind+#9+Group,Category) then Exit;
  if FStalkerPageTotals.TryGetValue(ProviderKind+#9+Category,N) and (N>=0) then
    Result := Format('%s (%d)',[Caption,N]);
  // Unknown totals deliberately have no numeric badge. Loaded rows are not
  // authoritative totals for an incomplete VOD or series query.
end;

procedure TFrmIPTV.RefreshStalkerCountLabels;
var Kind, Caption, Group: string; N, ID, Row: Integer; Selected: TObject;
begin
  if FClosingForm or not Assigned(FVisibleCategories) or not Assigned(lstCategories) then Exit;
  if (FStalkerPortal='') or (FStalkerMAC='') then Exit;
  if (FSection=0) and Assigned(FStudioSurface) then
  begin
    FStudioSurface.FHomeStale := True;
    FStudioSurface.Invalidate;
  end;
  for var BuiltIn := 4 to 5 do
  begin
    Kind := IfThen(BuiltIn=4,'Movies / VOD','Series');
    Caption := StalkerCountCaption(Kind,'',Translate(Kind),-1);
    Row := lstCategories.Items.IndexOfObject(TObject(NativeInt(BuiltIn)));
    if (Row>=0) and (lstCategories.Items[Row]<>Caption) then lstCategories.Items[Row] := Caption;
  end;
  if not (FSection in [2,3]) then Exit;
  Kind := IfThen(FSection=2,'Movies / VOD','Series');
  Selected := nil;
  if FVisibleCategories.ItemIndex>=0 then
    Selected := FVisibleCategories.Items.Objects[FVisibleCategories.ItemIndex];
  FVisibleCategories.Items.BeginUpdate;
  try
    for Row := 0 to FVisibleCategories.Items.Count-1 do
    begin
      ID := NativeInt(FVisibleCategories.Items.Objects[Row]);
      if ID=FSection+2 then Caption := StalkerCountCaption(Kind,'',Translate(Kind),-1)
      else if (ID>=6) and (ID-6<FCategories.Count) then
      begin
        Group := FCategories[ID-6];
        Caption := StalkerCountCaption(Kind,Group,Group,-1);
      end
      else Continue;
      if FVisibleCategories.Items[Row]<>Caption then FVisibleCategories.Items[Row] := Caption;
    end;
    FVisibleCategories.ItemIndex := FVisibleCategories.Items.IndexOfObject(Selected);
  finally FVisibleCategories.Items.EndUpdate; end;
  if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
end;

// The viewer asks again: at once, whatever the waiting time was.
procedure TFrmIPTV.ReloadStalkerPage;
begin
  FStalkerPageBackoff.Remove(ActiveStalkerPageKey);
  RequestSelectedStalkerPage(True);
end;

procedure TFrmIPTV.CountRefreshTick(Sender: TObject);
begin
  FCountRefreshTimer.Enabled := False;
  if not FClosingForm then RefreshStalkerCountLabels;
end;

procedure TFrmIPTV.RestoreStalkerCounts(const Portal, MAC: string);
begin
  var Generation := FPreviewGeneration;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Current: TFunc<Boolean> := function: Boolean
    begin Result := Alive() and (Generation=FPreviewGeneration); end;
  var Apply: TProc<string> :=
    procedure(Counts: string)
    begin
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Generation<>FPreviewGeneration) then Exit;
        for var Line in Counts.Split([#13,#10],TStringSplitOptions.ExcludeEmpty) do
        begin
          var P := Line.Split([#9]);
          var Total: Integer;
          if Length(P)<>4 then Continue;
          if ((P[0]<>'vod') and (P[0]<>'series')) or not TryStrToInt(P[2],Total) or (Total<0) then Continue;
          var Category := P[1];
          if Category='*' then Category := '' else Category := TNetEncoding.URL.Decode(Category);
          var Key := P[0]+#9+Category;
          FStalkerPageTotals.AddOrSetValue(Key,Total);
          if Category='' then
          begin
            if P[0]='vod' then FPortalMovieTotal := FStalkerPageTotals[Key]
            else FPortalSeriesTotal := FStalkerPageTotals[Key];
          end;
        end;
        RefreshStalkerCountLabels;
        MeasureEvent('count_cache','',FStalkerPageTotals.Count,0,0);
      end));
    end;
  LoadStalkerCountSummary(Portal,MAC,Current,Apply);
  // Live provider totals replace cached ones as soon as page one answers.
  LoadStalkerSectionTotals(Portal,MAC,Current,Apply);
end;

procedure TFrmIPTV.UpdateStalkerCategoryCounts(FirstIndex: Integer);
var
  Groups: TDictionary<Integer, Boolean>;
  procedure SetCaption(ID: Integer; const Caption: string);
  begin
    var Row := lstCategories.Items.IndexOfObject(TObject(NativeInt(ID)));
    if Row >= 0 then
      begin
        if lstCategories.Items[Row]<>Caption then lstCategories.Items[Row] := Caption;
      end
    else
      lstCategories.Items.AddObject(Caption, TObject(NativeInt(ID)));
  end;
  procedure SyncVisible(ID: Integer; const Caption: string);
  begin
    if FVisibleCategories = nil then Exit;
    var Row := FVisibleCategories.Items.IndexOfObject(TObject(NativeInt(ID)));
    var Query := Trim(FCategorySearch.Text);
    if (Caption = '') or ((Query <> '') and not ContainsText(Caption, Query)) then
    begin
      if Row >= 0 then FVisibleCategories.Items.Delete(Row);
    end
    else if Row < 0 then
      FVisibleCategories.Items.AddObject(Caption, TObject(NativeInt(ID)))
    else
      FVisibleCategories.Items[Row] := Caption;
  end;
begin
  if RefreshChannelPolicy or FChannelPolicy.HasLimits then
  begin RebuildCategories; Exit; end;
  var SectionKind := '';
  case FSection of
    1: SectionKind := 'Live TV';
    2: SectionKind := 'Movies / VOD';
    3: SectionKind := 'Series';
  end;
  Groups := TDictionary<Integer, Boolean>.Create;
  try
    for var Index := FirstIndex to FChannels.Count - 1 do
    begin
      var Channel := FChannels[Index];
      if Channel.IsFavorite then Inc(FCatalogFavorites);
      var Kind := ClassifyMediaKind(Channel);
      if Kind = 'Series' then Inc(FCatalogSeries)
      else if Kind = 'Movies / VOD' then Inc(FCatalogMovies)
      else Inc(FCatalogLive);
      var GroupIndex := FCategories.IndexOf(Channel.Group);
      if Channel.Group = '' then Continue;
      if GroupIndex < 0 then GroupIndex := FCategories.Add(Channel.Group);
      FCategories.Objects[GroupIndex] := TObject(NativeInt(FCategories.Objects[GroupIndex]) + 1);
      var Key := Kind + #9 + Channel.Group;
      if (Channel.ProviderCategoryID <> '') and not FStalkerCatIDs.ContainsKey(Key) then
        FStalkerCatIDs.Add(Key, Channel.ProviderCategoryID);
      var Count: Integer;
      FSectionGroups.TryGetValue(Key, Count);
      FSectionGroups.AddOrSetValue(Key, Count + 1);
      Groups.AddOrSetValue(GroupIndex, True);
    end;
    lstCategories.Items.BeginUpdate;
    try
      SetCaption(1, Format(Translate('Favorites (%d)'), [FCatalogFavorites]));
      SetCaption(2, Format(Translate('All Channels (%d)'), [FChannels.Count]));
      if FCatalogMovies > 0 then
        SetCaption(4, StalkerCountCaption('Movies / VOD','',Translate('Movies / VOD'),FCatalogMovies));
      if FCatalogSeries > 0 then
        SetCaption(5, StalkerCountCaption('Series','',Translate('Series'),FCatalogSeries));
      var VisibleTop := FVisibleCategories.TopIndex;
      var Selected: TObject := nil;
      if lstCategories.ItemIndex >= 0 then
        Selected := lstCategories.Items.Objects[lstCategories.ItemIndex];
      FVisibleCategories.Items.BeginUpdate;
      try
        for var ID in TArray<Integer>.Create(1, 2, 4, 5) do
        begin
          var Row := lstCategories.Items.IndexOfObject(TObject(NativeInt(ID)));
          if (Row >= 0) and ((SectionKind = '') or (ID = FSection + 2)) then
            SyncVisible(ID, lstCategories.Items[Row]);
        end;
        for var GroupIndex in Groups.Keys do
        begin
          var Name := FCategories[GroupIndex];
          var ID := GroupIndex + 6;
          var Caption := Format('%s (%d)', [Name, NativeInt(FCategories.Objects[GroupIndex])]);
          SetCaption(ID, Caption);
          var Count: Integer;
          if SectionKind = '' then SyncVisible(ID, Caption)
          else if FSectionGroups.TryGetValue(SectionKind + #9 + Name, Count) then
            SyncVisible(ID, StalkerCountCaption(SectionKind,Name,Name,Count));
        end;
        FVisibleCategories.ItemIndex := FVisibleCategories.Items.IndexOfObject(Selected);
      finally
        FVisibleCategories.Items.EndUpdate;
      end;
      FVisibleCategories.UpdateScroll;
      if FVisibleCategories.Count > 0 then
        FVisibleCategories.TopIndex := EnsureRange(VisibleTop, 0, FVisibleCategories.Count - 1);
    finally
      lstCategories.Items.EndUpdate;
    end;
    if Assigned(FLibraryCount) then FLibraryCount.Caption := FormatFloat('#,##0', FChannels.Count);
  finally
    Groups.Free;
  end;
end;
procedure TFrmIPTV.MergeStalkerTitles(Titles: TObjectList<TIPTVChannel>);
var
  Ch: TIPTVChannel;
  Added: Integer;
begin
  if Titles = nil then Exit;
  Added := 0;
  Titles.OwnsObjects := False;
  for Ch in Titles do
  begin
    var Existing: TIPTVChannel;
    if (Ch.ProviderID <> '') and FStalkerTitleIDs.TryGetValue(Ch.ProviderID, Existing) then
    begin
      if (Ch.ArtworkPrimary<>'') and not StartsStr('artwork-disk://',Ch.ArtworkPrimary) then
      begin
        var KeepCurrent := Existing.ArtworkPrimary=Ch.ArtworkPrimary;
        if KeepCurrent then
        begin
          KeepCurrent := False;
          for var Candidate in Ch.ArtworkCandidates do
            if Candidate=Existing.LogoUrl then begin KeepCurrent := True; Break; end;
        end;
        Existing.ArtworkPrimary := Ch.ArtworkPrimary;
        Existing.ArtworkCandidates := Ch.ArtworkCandidates;
        if not KeepCurrent then Existing.LogoUrl := Ch.ArtworkPrimary;
      end;
      if Ch.Synopsis <> '' then Existing.Synopsis := Ch.Synopsis;
      Existing.Capabilities := Ch.Capabilities;
      Existing.PlaybackOptions := Copy(Ch.PlaybackOptions);
      if Ch.Name<>'' then Existing.Name := Ch.Name;
      if Ch.ProviderCategoryID<>'' then Existing.ProviderCategoryID := Ch.ProviderCategoryID;
      if Ch.Rating > 0 then
      begin
        Existing.Rating := Ch.Rating;
        Existing.RatingSource := Ch.RatingSource;
      end;
      if StartsText('stalker-cached://', Existing.StreamUrl) and
         not StartsText('stalker-cached://', Ch.StreamUrl) then
        Existing.StreamUrl := Ch.StreamUrl;
      Ch.Free;
      Continue;
    end;
    if Ch.ProviderID <> '' then FStalkerTitleIDs.Add(Ch.ProviderID, Ch);
    FChannels.Add(Ch);
    Inc(Added);
  end;
  ScheduleArtwork;
  if (Added=0) and not (FSection in [2,3]) then Exit;
  var CategoryID := NativeInt(2);
  var Selected := SelectedChannel;
  var ScrollAnchor: TIPTVChannel := nil;
  var AnchorKey := '';
  if Assigned(FStudioSurface) and
     (FStudioSurface.FFirstItem < FFilteredChannels.Count) then
  begin
    ScrollAnchor := FFilteredChannels[FStudioSurface.FFirstItem];
    AnchorKey := ScrollAnchorKey(ScrollAnchor);
  end;
  var ListTop := lstChannels.TopIndex;
  var GridTop := FLibraryGrid.TopRow;
  var Group := '';
  if lstCategories.ItemIndex >= 0 then
  begin
    CategoryID := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
    if CategoryID >= 6 then Group := FCategories[CategoryID - 6];
  end;
  if Added>0 then LoadFavorites(FChannels.Count - Added);
  UpdateStalkerCategoryCounts(FChannels.Count - Added);
  RefreshStalkerCountLabels;
  if Group <> '' then
  begin
    var GroupIndex := FCategories.IndexOf(Group);
    if GroupIndex >= 0 then CategoryID := GroupIndex + 6 else CategoryID := 2;
  end;
  var Index := lstCategories.Items.IndexOfObject(TObject(CategoryID));
  if Index >= 0 then lstCategories.ItemIndex := Index;
  if FSection <> 1 then
  begin
    if FSection in [2, 3] then FilterChannels(FChannels.Count - Added) else FilterChannels;
    if ScrollAnchor <> nil then
    begin
      var AnchorIndex := FindScrollAnchor(ScrollAnchor, AnchorKey, FStudioSurface.FFirstItem);
      if AnchorIndex >= 0 then FStudioSurface.FFirstItem := AnchorIndex;
      {$IFDEF QA_HOOK}QAWheelLog := QAWheelLog + Format(' anchor=%d', [AnchorIndex]);{$ENDIF}
    end;
    var SelectedIndex := FFilteredChannels.IndexOf(Selected);
    if SelectedIndex >= 0 then lstChannels.ItemIndex := SelectedIndex;
    if lstChannels.Count > 0 then
      lstChannels.TopIndex := EnsureRange(ListTop, 0, Max(0, lstChannels.Count - lstChannels.FScroll.FVisibleRows));
    if FLibraryGrid.Visible then
      FLibraryGrid.TopRow := EnsureRange(GridTop, 0, Max(0, FLibraryGrid.RowCount - FLibraryGrid.VisibleRowCount));
  end;
end;

procedure AddTypedCatalogItems(const Items: TArray<TIPTVCatalogItem>;
  Channels: TObjectList<TIPTVChannel>);
begin
  for var Item in Items do
    Channels.Add(ChannelFromCatalogItem(Item));
end;

procedure TFrmIPTV.PublishXtreamSection(const Items: TArray<TIPTVCatalogItem>; Section,
  Offset: Integer; Generation: Cardinal; const Alive: TFunc<Boolean>);
begin
  if not Alive() or (Generation <> FPreviewGeneration) then Exit;
  var Batch := Copy(Items, Offset, XtreamPublicationBatchSize(Offset));
  var Added := TObjectList<TIPTVChannel>.Create(True);
  try
    AddTypedCatalogItems(Batch, Added);
    MergeStalkerTitles(Added);
  finally
    Added.Free;
  end;
  var Next := Offset + Length(Batch);
  if Next >= Length(Items) then
  begin
    Exclude(FXtreamPending, Section);
    Include(FXtreamLoaded, Section);
    Exit;
  end;
  TThread.ForceQueue(nil, TThreadProcedure(
    procedure
    begin
      if Alive() then PublishXtreamSection(Items, Section, Next, Generation, Alive);
    end), 35);
end;

{$IFDEF QA_HOOK}
function TFrmIPTV.QAState: string;
begin
  var F := 'nil';
  if Screen.ActiveControl <> nil then F := Screen.ActiveControl.ClassName + '/' + Screen.ActiveControl.Name;
  Result := Format('section=%d count=%d virtual=%s first=%d max=%d cols=%d grid=%s gridrect=%dx%d focus=%s cats=%d catIdx=%d',
    [FSection, FFilteredChannels.Count, BoolToStr(FFilteredChannels.Virtual, True), FStudioSurface.FFirstItem,
     FStudioSurface.MaxFirstItem, FStudioSurface.VisibleColumns, BoolToStr(FLibraryGrid.Visible, True),
     FStudioSurface.GridRect.Width, FStudioSurface.GridRect.Height, F, lstCategories.Items.Count, lstCategories.ItemIndex]);
  var Under := FindVCLWindow(Mouse.CursorPos);
  var U := 'nil';
  if Under <> nil then U := Under.ClassName + '/' + Under.Name;
  Result := Result + Format(' rows=%d top=%d vis=%d ch=%d rh=%d bar=%s barrect=%d,%d,%d,%d gridb=%d,%d,%d,%d under=%s nav=%s',
    [FLibraryGrid.RowCount, FLibraryGrid.TopRow, FLibraryGrid.VisibleRowCount, FLibraryGrid.ClientHeight,
     FLibraryGrid.DefaultRowHeight, BoolToStr(FLibraryScroll.Visible, True), FLibraryScroll.Left, FLibraryScroll.Top,
     FLibraryScroll.Width, FLibraryScroll.Height, FLibraryGrid.Left, FLibraryGrid.Top, FLibraryGrid.Width,
     FLibraryGrid.Height, U, BoolToStr(FStudioSurface.FNav.Active, True)]);
  if Assigned(FVisibleCategories) then
    Result := Result + Format(' cat[top=%d y=%d h=%d ph=%d sb=%d sbtop=%d sbvis=%s hwnd=%d]', [FVisibleCategories.TopIndex,
      FVisibleCategories.Top, FVisibleCategories.Height, FVisibleCategories.Parent.Height,
      FVisibleCategories.FScroll.FTopRow, FVisibleCategories.FScroll.Top, BoolToStr(FVisibleCategories.FScroll.Visible, True),
      FVisibleCategories.Handle]);
  Result := Result + ' log:' + QAWheelLog + ' partial=' + BoolToStr(FCompatibilityPartial, True) +
    ' channels=' + IntToStr(FChannels.Count) + ' timings=' + FLastDownloadTimings;
  var Parent := FLibraryGrid.Parent;
  while Parent <> nil do begin Result := Result + ' <' + Parent.ClassName + ':' + BoolToStr(Parent.Visible, True); Parent := Parent.Parent; end;
end;
{$ENDIF}

procedure TFrmIPTV.RequestSelectedStalkerPage(NextPage: Boolean);
begin
  if FFilteredChannels.Virtual then Exit;
  if FXtreamTyped then
  begin
    var Section := FSection;
    if not (Section in [2,3]) or (Section in FXtreamLoaded) or
       (Section in FXtreamPending) then Exit;
    Include(FXtreamPending, Section);
    var Generation := FPreviewGeneration;
    var Alive: TFunc<Boolean> := FLogoWindowAlive;
    LoadXtreamSection(FLastM3USource, Section - 1,
      procedure(Items: TArray<TIPTVCatalogItem>; Success: Boolean)
      begin
        if not Alive() or (Generation <> FPreviewGeneration) then Exit;
        if Success then PublishXtreamSection(Items, Section, 0, Generation, Alive)
        else Exclude(FXtreamPending, Section);
      end, FXtreamRefresh);
    Exit;
  end;
  if not (FSection in [2, 3]) or (FStalkerPortal = '') or (FStalkerMAC = '') then Exit;
  var Kind := 'vod';
  var MediaKind := 'Movies / VOD';
  if FSection = 3 then
  begin
    Kind := 'series';
    MediaKind := 'Series';
  end;
  var CategoryID := '';
  var Title := '';
  if lstCategories.ItemIndex >= 0 then
  begin
    var ID := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
    if ID >= 6 then
    begin
      Title := FCategories[ID - 6];
      if not FStalkerCatIDs.TryGetValue(MediaKind + #9 + Title, CategoryID) then Exit;
    end;
  end;
  if not NextPage and not FStalkerSearchTimer.Enabled then
    FStalkerSearchText := Copy(Trim(edtSearch.Text),1,256);
  var SearchTerm := FStalkerSearchText;
  var Key := Kind + #9 + CategoryID;
  if SearchTerm<>'' then Key := Key+#9+THashSHA2.GetHashString(SearchTerm);
  if FLoadedStalkerCats.ContainsKey(Key) then Exit; // coalesce; no chained page demand
  var State := spsIdle;
  FStalkerPageStates.TryGetValue(Key, State);
  var Page := 1;
  if FStalkerNextPage.TryGetValue(Key, Page) then
  begin
    if (Page = 0) or (not NextPage and (State <> spsFailed)) then Exit;
  end
  else Page := 1;
  var Backoff: TStalkerPageBackoff;
  if FStalkerPageBackoff.TryGetValue(Key, Backoff) and
     (GetTickCount64 < Backoff.RetryAt) then
  begin
    if Backoff.Failures<=2 then
    begin
      if not Assigned(FStalkerRetryTimer) then
      begin
        FStalkerRetryTimer := TTimer.Create(Self);
        FStalkerRetryTimer.Enabled := False;
        FStalkerRetryTimer.OnTimer := RetrySelectedStalkerPage;
      end;
      FStalkerRetryKey := Key;
      FStalkerRetryGeneration := FPreviewGeneration;
      var NowTick := GetTickCount64;
      if Backoff.RetryAt>NowTick then
        FStalkerRetryTimer.Interval := Cardinal(Backoff.RetryAt-NowTick)+25
      else FStalkerRetryTimer.Interval := 25;
      FStalkerRetryTimer.Enabled := True;
    end;
    Exit;
  end;
  if FLoadedStalkerCats.Count >= 2 then
  begin
    FStalkerPendingNext := NextPage or
      ((FStalkerPendingKey=Key) and FStalkerPendingNext);
    FStalkerPendingKey := Key;
    if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
    Exit;
  end;
  if FStalkerPendingKey=Key then FStalkerPendingKey := '';
  FLoadedStalkerCats.Add(Key, True);
  FStalkerPageStates.AddOrSetValue(Key, spsLoading);
  MeasureEvent('page_request',Key,Page,0,0);
  if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
  var Generation := FPreviewGeneration;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  LoadStalkerPage(FStalkerPortal, FStalkerMAC, Kind, CategoryID, Title, Page,
    function: Boolean
    begin
      Result := Alive() and (Generation = FPreviewGeneration);
    end,
    procedure(Content: string; Success: Boolean; Rows, Total, RequestedPage: Integer)
    begin
      var Titles := TObjectList<TIPTVChannel>.Create(True);
      var GuideURL: string;
      try
        if Success then ParseCatalog(Content, Titles, GuideURL);
      except
        Success := False;
      end;
      TThread.Queue(nil, TThreadProcedure(
        procedure
        begin
          try
            if not Alive() or (Generation <> FPreviewGeneration) then Exit;
            FLoadedStalkerCats.Remove(Key);
            var ExistingIDs: TDictionary<string, Boolean> := nil;
            FStalkerPageIDs.TryGetValue(Key,ExistingIDs);
            var NewIDs := TDictionary<string,Boolean>.Create;
            try
              for var Item in Titles do
                if (Item.ProviderID<>'') and ((RequestedPage=1) or
                   not Assigned(ExistingIDs) or not ExistingIDs.ContainsKey(Item.ProviderID)) then
                  NewIDs.AddOrSetValue(Item.ProviderID,True);
              var PriorCount := 0;
              if (RequestedPage>1) and Assigned(ExistingIDs) then PriorCount := ExistingIDs.Count;
              var Advertised := Total;
              if (Advertised<0) and (RequestedPage>1) then
                if not FStalkerPageTotals.TryGetValue(Key,Advertised) then Advertised := -1;
              var KnownIncomplete := (Advertised>=0) and (PriorCount<Advertised);
              var InvalidPage := (Rows>0) and (NewIDs.Count=0);
              if (Rows=0) and KnownIncomplete then InvalidPage := True;
              if (RequestedPage=1) and (Rows>0) and (Titles.Count=0) then InvalidPage := True;
              // A repeated/empty append with a positive outstanding total must
              // stay on the same page and use the ordinary bounded retry.
              if InvalidPage then Success := False;
            finally NewIDs.Free; end;
            if not Success then
            begin
              MeasureEvent('page_failed',Key,RequestedPage,Rows,Total);
              var Retry: TStalkerPageBackoff;
              FStalkerPageBackoff.TryGetValue(Key, Retry);
              Retry.Failures := Min(5, Retry.Failures + 1);
              var Delay := 2000 shl (Retry.Failures - 1);
              Retry.RetryAt := GetTickCount64 + UInt64(Delay);
              FStalkerPageBackoff.AddOrSetValue(Key, Retry);
              FStalkerPageStates.AddOrSetValue(Key, spsFailed);
              FStalkerNextPage.AddOrSetValue(Key, RequestedPage);
              if Key = ActiveStalkerPageKey then
              begin
                if Retry.Failures <= 2 then
                begin
                  if not Assigned(FStalkerRetryTimer) then
                  begin
                    FStalkerRetryTimer := TTimer.Create(Self);
                    FStalkerRetryTimer.Enabled := False;
                    FStalkerRetryTimer.OnTimer := RetrySelectedStalkerPage;
                  end;
                  FStalkerRetryKey := Key;
                  FStalkerRetryGeneration := Generation;
                  FStalkerRetryTimer.Interval := Delay + 25;
                  FStalkerRetryTimer.Enabled := True;
                end;
                // A failed append or warm revalidation keeps prior cards and
                // their known count. The loading/status chip shows the error.
                if FFilteredChannels.Count=0 then
                begin
                  lblChannelCount.Caption := Translate('Connection failed');
                  lblChannelCount.Show;
                  FResultBadge.Hide;
                  FResultUnit.Hide;
                  LayoutResultCount;
                end;
                if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
                TraceStalkerView(Key);
              end;
              Exit;
            end;
            FStalkerPageBackoff.Remove(Key);
            var LoadedRows: Integer;
            FStalkerPageRows.TryGetValue(Key, LoadedRows);
            if RequestedPage=1 then LoadedRows := 0;
            Inc(LoadedRows, Rows);
            FStalkerPageRows.AddOrSetValue(Key, LoadedRows);
            var Next := RequestedPage + 1;
            if RequestedPage=1 then FStalkerPageTotals.Remove(Key);
            if Total >= 0 then FStalkerPageTotals.AddOrSetValue(Key, Total);
            var Expected := -1;
            if not FStalkerPageTotals.TryGetValue(Key, Expected) then Expected := -1;
            var OldCount := 0;
            if (RequestedPage>1) and Assigned(ExistingIDs) then OldCount := ExistingIDs.Count;
            SetStalkerPageMembership(Key,Titles,RequestedPage=1);
            var IDs := FStalkerPageIDs[Key];
            var EmptyPages: Integer;
            FStalkerEmptyPages.TryGetValue(Key, EmptyPages);
            if IDs.Count = OldCount then Inc(EmptyPages) else EmptyPages := 0;
            FStalkerEmptyPages.AddOrSetValue(Key, EmptyPages);
            if ((Expected >= 0) and (IDs.Count >= Expected)) or
               ((Rows = 0) and (Expected < 0)) then
            begin
              Next := 0;
              FStalkerPageStates.AddOrSetValue(Key, spsReady);
            end
            else if (Rows = 0) or (EmptyPages >= 3) or (RequestedPage >= 100000) then
            begin
              Next := RequestedPage;
              FStalkerEmptyPages.AddOrSetValue(Key, 0);
              FStalkerPageStates.AddOrSetValue(Key, spsFailed);
              FStalkerNextPage.AddOrSetValue(Key, RequestedPage);
            end
            else
              FStalkerPageStates.AddOrSetValue(Key, spsPartial);
            FStalkerNextPage.AddOrSetValue(Key, Next);
            if (SearchTerm='') and (CategoryID = '') and (Total >= 0) then
              if Kind = 'vod' then FPortalMovieTotal := Total else FPortalSeriesTotal := Total;
            MeasureEvent('page_commit',Key,RequestedPage,Rows,Total);
            MergeStalkerTitles(Titles);
            if Key=ActiveStalkerPageKey then ScheduleArtwork;
            if Next <> RequestedPage then RequestSelectedStalkerPage(False);
          finally
            Titles.Free;
            if Alive() and (Generation=FPreviewGeneration) then ServicePendingStalkerPage;
          end;
        end));
    end,
    procedure(Content: string; CachedPage: Integer; Resuming: Boolean)
    begin
      var Titles := TObjectList<TIPTVChannel>.Create(True);
      var GuideURL: string;
      try
        ParseCatalog(Content, Titles, GuideURL);
        for var Channel in Titles do
          if StartsText('stalker-cached://', Channel.StreamUrl) then
            Channel.StreamUrl := 'stalker-cached://' + IntToStr(CachedPage) + '/' + TNetEncoding.URL.Encode(CategoryID)
              + '/' + Channel.ProviderID;
      except
        Titles.Free;
        Exit;
      end;
      TThread.Queue(nil, TThreadProcedure(
        procedure
        begin
          try
            if not Alive() or (Generation <> FPreviewGeneration) then Exit;
            if (CachedPage=1) and not FStalkerPageOrder.ContainsKey(Key) then
            begin
              var CachedTotal := -1;
              var Match := TRegEx.Match(Content,'(?m)^#VLC-PORTAL-TOTAL:(\d+)\r?$');
              if Match.Success then TryStrToInt(Match.Groups[1].Value,CachedTotal);
              if (CachedTotal>=Titles.Count) and (CachedTotal>=0) and
                 not FStalkerPageTotals.ContainsKey(Key) then
                FStalkerPageTotals.Add(Key,CachedTotal);
              SetStalkerPageMembership(Key,Titles,True);
              MeasureEvent('page_cache',Key,CachedPage,Titles.Count,CachedTotal);
              MergeStalkerTitles(Titles);
            end;
          finally
            Titles.Free;
          end;
        end));
    end,'',nil,'',SearchTerm);
end;
function TFrmIPTV.ActiveStalkerPageKey: string;
begin
  Result := '';
  if not (FSection in [2, 3]) then Exit;
  var Kind := IfThen(FSection = 2, 'vod', 'series');
  var CategoryID := '';
  if lstCategories.ItemIndex >= 0 then
  begin
    var Category := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
    if Category >= 6 then
    begin
      var MediaKind := IfThen(FSection = 2, 'Movies / VOD', 'Series');
      if not FStalkerCatIDs.TryGetValue(MediaKind + #9 + FCategories[Category - 6], CategoryID) then
        Exit;
    end;
  end;
  Result := Kind + #9 + CategoryID;
  if FStalkerSearchText<>'' then Result := Result+#9+THashSHA2.GetHashString(FStalkerSearchText);
end;

procedure TFrmIPTV.RetrySelectedStalkerPage(Sender: TObject);
begin
  FStalkerRetryTimer.Enabled := False;
  if FClosingForm or not Showing or (FStalkerRetryGeneration <> FPreviewGeneration) or
     (FStalkerRetryKey <> ActiveStalkerPageKey) then Exit;
  RequestSelectedStalkerPage(True);
end;


procedure TFrmIPTV.StartStalkerOnDemand;
begin
  if (FStalkerPortal = '') or (FStalkerMAC = '') then Exit;
  // Started as soon as the live list is visible (cache or first page); the
  // end of a long live download must not restart the movie/series state.
  if FOnDemandGeneration = FPreviewGeneration then Exit;
  FOnDemandGeneration := FPreviewGeneration;
  FMovieLoadFinished := False;
  FSeriesLoadFinished := False;
  FCatalogLoadFailed := False;
  FMovieLoadFailed := False;
  FSeriesLoadFailed := False;
  FStalkerTitleIDs.Clear;
  for var Channel in FChannels do
    if Channel.ProviderID <> '' then
      FStalkerTitleIDs.AddOrSetValue(Channel.ProviderID, Channel);
  var Generation := FPreviewGeneration;
  var WindowAlive: TFunc<Boolean> := FLogoWindowAlive;
  var Cancelled: Integer := 0;
  FCancelStalkerCatalog := procedure begin System.SyncObjs.TInterlocked.Exchange(Cancelled, 1); end;
  var IsCurrent: TFunc<Boolean> := function: Boolean
    begin
      Result := WindowAlive() and (System.SyncObjs.TInterlocked.CompareExchange(Cancelled, 0, 0) = 0);
    end;
  var CategoriesReady: TProc<string, string> :=
    procedure(MediaKind, CatLines: string)
    begin
      TThread.Queue(nil, TThreadProcedure(
        procedure
        begin
          if not WindowAlive() or (Generation <> FPreviewGeneration) then Exit;
          var Lines := TStringList.Create;
          try
            Lines.Text := CatLines;
            for var Line in Lines do
            begin
              var Tab := Pos(#9, Line);
              if Tab <= 1 then Continue;
              var CatId := Copy(Line, 1, Tab - 1);
              var CatTitle := Copy(Line, Tab + 1, MaxInt);
              if (CatId <> '') and (CatTitle <> '') then
                FStalkerCatIDs.AddOrSetValue(MediaKind + #9 + CatTitle, CatId);
            end;
          finally
            Lines.Free;
          end;
          var PrevCat := NativeInt(2);
          if lstCategories.ItemIndex >= 0 then
            PrevCat := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
          var PrevGroup := '';
          if PrevCat >= 6 then PrevGroup := FCategories[PrevCat - 6];
          RebuildCategories;
          if PrevGroup <> '' then
          begin
            var GI := FCategories.IndexOf(PrevGroup);
            if GI >= 0 then PrevCat := GI + 6;
          end;
          var Idx := lstCategories.Items.IndexOfObject(TObject(PrevCat));
          if (PrevCat=2) and (FSection in [2,3]) then
          begin
            var BuiltIn := lstCategories.Items.IndexOfObject(TObject(NativeInt(FSection+2)));
            if BuiltIn>=0 then Idx := BuiltIn;
          end;
          if Idx >= 0 then lstCategories.ItemIndex := Idx;
          FindCategory(nil);
          LayoutStudio(nil);
          if FSection in [2,3] then
          begin
            FilterChannels;
            RequestSelectedStalkerPage(False);
          end;
        end));
    end;
  LoadStalkerCategories(FStalkerPortal, FStalkerMAC, CategoriesReady, IsCurrent);
  RequestSelectedStalkerPage(False);
end;

procedure TFrmIPTV.PrepareDownloadedCatalog(const Content: string);
var
  CatalogText, CacheFile: string;
  WindowAlive: TFunc<Boolean>;
begin
  CatalogText := Content;
  CacheFile := FCatalogCacheFile;
  var CatalogBase := FRequestURL;
  var Generation := FPreviewGeneration;
  var KeyScope := CurrentSourceKey;
  var Secrets: TArray<string> := nil;
  if chkRememberPortal.Checked and not rbDemo.Checked then
    Secrets := [edtServerUrl.Text, edtUsernameOrMac.Text, edtPassword.Text];
  WindowAlive := FLogoWindowAlive;
  FCachePreparing := True;
  var Worker := TThread.CreateAnonymousThread(
    procedure
    begin
      var Channels := TObjectList<TIPTVChannel>.Create(True);
      var GuideURL: string;
      try
        // Made ready here, so saving the profile does not hold the window.
        for var Secret in Secrets do
          try ProtectIPTVSecret(Secret); except end;
        ParseCatalog(CatalogText, Channels, GuideURL,CatalogBase);
        for var Ch in Channels do Ch.ReadyKey := ScopedItemKey(KeyScope,Ch.MediaKind,Ch.ProviderID,Ch.StreamUrl);
        if Channels.Count > 0 then SaveCatalogCache(CacheFile, CatalogText);
      except
        Channels.Clear;
      end;
      TThread.Queue(nil, TThreadProcedure(
        procedure
        var
          Selection, TopChannel, GridChannel: string;
          CategoryID, ListTop, GridTop: Integer;
          CategoryName, SelectionName, SelectionGroup, TopName, TopGroup: string;
          function URLAt(Index: Integer): string;
          begin
            Result := '';
            if (Index >= 0) and (Index < FFilteredChannels.Count) then
              Result := FFilteredChannels[Index].StreamUrl;
          end;
          function FindURL(const URL: string; const Name: string = ''; const Group: string = ''): Integer;
          begin
            for var Row in FFilteredChannels do
              if (URL<>'') and (Row.StreamUrl=URL) then Exit(FFilteredChannels.IndexOf(Row));
            // Never bind a selection by display name: duplicates are common.
            Result := -1;
          end;
        begin
          try
            if not WindowAlive() or (Generation<>FPreviewGeneration) then Exit;
            FCachePreparing := False;
            var HadPreview := FCatalogPreview;
            FKeepPreviewChannels := HadPreview and (FSection <> 0);
            FCatalogPreview := False;
            FRequest := nil;
            SetConnecting(False);
            btnConnectPortal.Enabled := True;
            btnConnectPortal.Caption := Translate('Connect');
            btnRefresh.Enabled := True;
            // A portal may sell films and series only: its library still opens.
            if (Channels.Count = 0) and (FStalkerPortal = '') then
            begin
              lblChannelCount.Caption := Translate('Connection failed');
              LayoutResultCount;
              PlayerMessage('The source contains no channels. Select an M3U channel playlist.');
              Exit;
            end;
            CategoryID := 2;
            ListTop := 0;
            GridTop := 0;
            if HadPreview then
            begin
              if lstCategories.ItemIndex >= 0 then
                CategoryID := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
              if CategoryID >= 6 then CategoryName := FCategories[CategoryID - 6];
              Selection := URLAt(lstChannels.ItemIndex);
              ListTop := lstChannels.TopIndex;
              TopChannel := URLAt(ListTop);
              var SelectedChannelBefore := SelectedChannel;
              if SelectedChannelBefore <> nil then
              begin
                SelectionName := SelectedChannelBefore.Name;
                SelectionGroup := SelectedChannelBefore.Group;
              end;
              if TopChannel <> '' then
              begin
                TopName := FFilteredChannels[ListTop].Name;
                TopGroup := FFilteredChannels[ListTop].Group;
              end;
              GridTop := FLibraryGrid.TopRow;
              GridChannel := URLAt(GridTop * FLibraryGrid.ColCount);
            end;
            InstallCatalogSnapshot(Channels);
            FGuideURL := GuideURL;
            FLastM3USource := FRequestURL;
            if KeyScope<>CurrentSourceKey then
              for var Ch in FChannels do Ch.ReadyKey := '';
            LoadFavorites;
            RebuildCategories;
            if HadPreview then
            begin
              if CategoryName <> '' then
              begin
                var Group := FCategories.IndexOf(CategoryName);
                if Group >= 0 then CategoryID := Group + 6 else CategoryID := 2;
              end;
              var Category := lstCategories.Items.IndexOfObject(TObject(NativeInt(CategoryID)));
              if Category >= 0 then lstCategories.ItemIndex := Category;
            end;
            FilterChannels;
            if HadPreview then
            begin
              var Selected := FindURL(Selection, SelectionName, SelectionGroup);
              if Selected >= 0 then lstChannels.ItemIndex := Selected;
              var TopIndex := FindURL(TopChannel, TopName, TopGroup);
              if TopIndex < 0 then TopIndex := ListTop;
              if lstChannels.Count > 0 then
                lstChannels.TopIndex := EnsureRange(TopIndex, 0, Max(0, lstChannels.Count - lstChannels.FScroll.FVisibleRows));
              var GridIndex := FindURL(GridChannel);
              if GridIndex >= 0 then GridTop := GridIndex div FLibraryGrid.ColCount;
              if FLibraryGrid.Visible then
                FLibraryGrid.TopRow := EnsureRange(GridTop, 0, Max(0, FLibraryGrid.RowCount - FLibraryGrid.VisibleRowCount));
            end;
            if HadPreview or pnlWelcomeHub.Visible then SavePortalProfile;
            if pnlWelcomeHub.Visible then RevealLibrary;
            UpdateChannelInfoPanel;
            StartStalkerOnDemand;
          finally
            Channels.Free;
          end;
        end));
    end);
  Worker.Start;
end;

procedure TFrmIPTV.RefreshProgrammeGuide(Sender: TObject);
begin
  if FClosingForm or not Visible then Exit;
  PollSubscriptionHealth;
  RefreshChannelPolicy;
  if FPolicyDirty then ApplyPolicyChange;
  GuideTick(Sender);
  if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
end;

procedure TFrmIPTV.GuideTick(Sender: TObject);
begin
  if FClosingForm or not Visible or (FGuide = nil) then Exit;
  UpdateChannelInfoPanel;
  if Assigned(FLibraryGrid) and FLibraryGrid.Visible and (FHomeHistory or (FSection = 4)) then
    FLibraryGrid.Invalidate;
end;

procedure TFrmIPTV.DownloadTick(Sender: TObject);
var Request: IPlaylistRequest;
begin
  if FRequest = nil then Exit;
  if FCachePreparing or not FRequest.Finished then
  begin
    TellConnection(Format(Translate('Connecting to source (%d s)'), [(GetTickCount64 - FConnectingSince) div 1000]));
    Exit;
  end;
  if ((FCachedCatalog <> '') or FCatalogPreview) and
     (lstChannels.FScroll.FDragging or FVisibleCategories.FScroll.FDragging or
      FLibraryScroll.FDragging or (GetTickCount64 - FLastCatalogInteraction < 450)) then Exit;
  FRequestTimer.Enabled := False;
  Request := FRequest;
  FLastDownloadTimings := Request.Timings;
  {$IFDEF QA_HOOK}QAWheelLog := QAWheelLog + ' err=' + Request.ErrorText;{$ENDIF}
  var CatalogDetails:ITypedCatalogDetails;
  if not FLoadingGuide and Supports(Request,ITypedCatalogDetails,CatalogDetails) then
  begin
    FCompatibilityPartial:=CatalogDetails.PartialCatalog;
    if FCompatibilityPartial then
      FCoreStatus:=IPTVText('The current catalog displays up to 2,000 entries. Synchronize and browse the indexed library for the complete catalog.',
        'يعرض الكتالوج الحالي حتى ٢٠٠٠ عنصر. زامن المكتبة المفهرسة وتصفحها للوصول إلى الكتالوج كاملًا.');
    edtSearch.Hint:=FCoreStatus; edtSearch.ShowHint:=FCompatibilityPartial;
  end;
  var Typed: ITypedCatalogRequest;
  if not FLoadingGuide and Supports(Request, ITypedCatalogRequest, Typed) and Typed.HasTypedCatalog then
  begin
    FRequest := nil;
    SetConnecting(False);
    btnConnectPortal.Enabled := True;
    btnConnectPortal.Caption := Translate('Connect');
    btnRefresh.Enabled := True;
    var Incoming := TObjectList<TIPTVChannel>.Create(True);
    try
      AddTypedCatalogItems(Typed.CatalogItems, Incoming);
      InstallCatalogSnapshot(Incoming);
      var Connection:TProviderConnection;
      FXtreamTyped:=TryParseXtreamSource(FRequestURL,Connection);
      FLastM3USource := FRequestURL;
      var Details:ITypedCatalogDetails;
      if Supports(Request,ITypedCatalogDetails,Details) then
      begin
        FXtreamTyped:=Details.NativeXtream;
        FGuideURL:=Details.GuideURL; FCompatibilityPartial:=Details.PartialCatalog;
        if FCompatibilityPartial then
          FCoreStatus:=IPTVText('The compatibility catalog displays up to 2,000 entries. Synchronize and browse the indexed library for the complete catalog.',
            'يعرض الكتالوج الحالي حتى ٢٠٠٠ عنصر. زامن المكتبة المفهرسة وتصفحها للوصول إلى الكتالوج كاملًا.');
        edtSearch.Hint:=FCoreStatus; edtSearch.ShowHint:=FCompatibilityPartial;
      end;
      FCachedCatalog := '';
      FCatalogPreview := False;
      LoadFavorites;
      RebuildCategories;
      FilterChannels;
      SavePortalProfile;
      if pnlWelcomeHub.Visible then RevealLibrary;
      RequestSelectedStalkerPage(False);
    finally
      Incoming.Free;
    end;
    Exit;
  end;
  if not FLoadingGuide and (FCachedCatalog = '') and (Request.ErrorText = '') then
  begin
    PrepareDownloadedCatalog(Request.Content);
    Exit;
  end;
  FRequest := nil;
  SetConnecting(False);
  btnConnectPortal.Enabled := True;
  btnConnectPortal.Caption := Translate('Connect');
  btnRefresh.Enabled := True;
  if Request.ErrorText <> '' then
  begin
    if not FLoadingGuide and (Request.ErrorText='Source authorization failed.') then
    begin
      Inc(FPreviewGeneration);
      if Assigned(FCancelStalkerCatalog) then FCancelStalkerCatalog();
      ResetSourceData; RetireCatalog; ResetArtworkSource;
      FStalkerPageOrder.Clear; FStalkerPageStates.Clear; FStalkerNextPage.Clear;
      FXtreamLoaded := []; FXtreamPending := []; FCatalogPreview := False;
      ShowConnectionHub(True);
      PlayerMessage(Request.ErrorText);
      Exit;
    end;
    if FCachedCatalog <> '' then
    begin
      FCachedCatalog := '';
      Exit;
    end;
    FLoadingGuide := False;
    FCatalogPreview := False;
    if FHubHiddenForCache and (FChannels.Count = 0) then ShowConnectionHub(True);
    FHubHiddenForCache := False;
    lblChannelCount.Caption := Translate('Connection failed');
    LayoutResultCount;
    if pnlWelcomeHub.Visible then
      PlayerMessage(Translate('Could not connect. Check the source details and try again.') +
        sLineBreak + Request.ErrorText)
    else
      PlayerMessage(Request.ErrorText);
    Exit;
  end;
  if FLoadingGuide then
  begin
    FLoadingGuide := False;
    LoadGuideAsync(Request.Content,False);
    Exit;
  end;
  var UsedCache := FCachedCatalog <> '';
  var Unchanged := UsedCache and (FCachedCatalog = Request.Content);
  var CategoryID: NativeInt := 2;
  var CategoryGroup := '';
  if UsedCache and (lstCategories.ItemIndex >= 0) then
  begin
    CategoryID := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
    if CategoryID >= 6 then CategoryGroup := FCategories[CategoryID - 6];
  end;
  var ChannelTop := lstChannels.TopIndex;
  var GridTop := FLibraryGrid.TopRow;
  if not Unchanged then
  begin
    var Incoming := TObjectList<TIPTVChannel>.Create(True);
    try
      var IncomingGuide: string;
      ParseCatalog(Request.Content,Incoming,IncomingGuide,FRequestURL);
      if Incoming.Count=0 then
      begin
        // Do not replace a good live snapshot with an empty refresh (or
        // attempt to parse the #LOADED# sentinel as a playlist).
        if not UsedCache then
        begin
          PlayerMessage('The source contains no channels. Select an M3U channel playlist.');
          Exit;
        end;
        Unchanged := True;
      end
      else
      begin
        FGuideURL := IncomingGuide;
        FLastM3USource := FRequestURL;
        InstallCatalogSnapshot(Incoming);
        LoadFavorites;
        RebuildCategories;
        FilterChannels;
      end;
    finally Incoming.Free; end;
    if UsedCache and (CategoryID <> 2) then
    begin
      if CategoryGroup <> '' then
      begin
        var GroupIndex := FCategories.IndexOf(CategoryGroup);
        if GroupIndex >= 0 then CategoryID := GroupIndex + 6
        else CategoryID := 2;
      end;
      var CategoryIndex := lstCategories.Items.IndexOfObject(TObject(CategoryID));
      if CategoryIndex >= 0 then
      begin
        lstCategories.ItemIndex := CategoryIndex;
        FilterChannels;
      end;
    end;
    if UsedCache and (lstChannels.Count > 0) then
    begin
      lstChannels.TopIndex := EnsureRange(ChannelTop, 0, Max(0, lstChannels.Count - lstChannels.FScroll.FVisibleRows));
      FLibraryGrid.TopRow := EnsureRange(GridTop, 0, Max(0, FLibraryGrid.RowCount - FLibraryGrid.VisibleRowCount));
    end;
  end;
  if (FChannels.Count > 0) and (not Unchanged or (FCachedCatalog = Request.Content)) then
    SaveCatalogCache(FCatalogCacheFile, Request.Content);
  FCachedCatalog := '';
  if FChannels.Count = 0 then
  begin
    PlayerMessage('The source contains no channels. Select an M3U channel playlist.');
    Exit;
  end;
  FLastM3USource := FRequestURL;
  if pnlWelcomeHub.Visible then
  begin
    SavePortalProfile;
    RevealLibrary;
  end;
  UpdateChannelInfoPanel;
  StartStalkerOnDemand;
end;

procedure TFrmIPTV.TellConnection(const Words: string);
begin
  if (FConnectionNote = Words) or (FHubHeading = nil) then Exit;
  FConnectionNote := Words;
  var Source := Max(0, FHubRail.ItemIndex);
  if Words = '' then FHubHeading.Tell(Translate(SourceNames[Source]), Translate(SourceHelp[Source]))
  else FHubHeading.Tell(Translate(SourceNames[Source]), Words);
end;

procedure TFrmIPTV.SetConnecting(Value: Boolean);
begin
  if Value then FConnectingSince := GetTickCount64;
  if Value then TellConnection(Translate('Connecting to source')) else TellConnection('');
  for var Field in TArray<TEdit>.Create(edtServerUrl, edtUsernameOrMac, edtPassword) do Field.ReadOnly := Value;
  chkRememberPortal.Enabled := not Value;
  if FHubRail <> nil then FHubRail.Enabled := not Value;
end;

function HasEpisodeMarker(const Name: string): Boolean;
begin
  // Skip the regular expression for channel names with no season-number prefix.
  for var I := 1 to Length(Name) - 1 do
    if CharInSet(Name[I], ['s', 'S']) and CharInSet(Name[I + 1], ['0'..'9']) then
      Exit(TRegEx.IsMatch(Name, 'S\d{1,2}\s*E\d{1,2}', [roIgnoreCase]));
  Result := False;
end;

function ClassifyMediaKind(Ch: TIPTVChannel): string;
var
  LowerUrl, LowerGroup: string;
begin
  if Ch = nil then Exit('Live TV');
  if Ch.MediaKind <> '' then Exit(Ch.MediaKind);
  if StartsText('stalker-cmd://', Ch.StreamUrl) or ContainsText(Ch.Name, '24/7') then
  begin
    Ch.MediaKind := 'Live TV';
    Exit(Ch.MediaKind);
  end;
  // Split returns an empty array for an empty URL (e.g. a favourite restored
  // without its stream URL), so do not index it blindly.
  var UrlParts := Ch.StreamUrl.Split(['?', '#'], 2);
  if Length(UrlParts) > 0 then
    LowerUrl := LowerCase(UrlParts[0])
  else
    LowerUrl := '';
  LowerGroup := LowerCase(Ch.Group);
  if ContainsText(LowerUrl, '/series/') or ContainsText(LowerGroup, 'series') or
     HasEpisodeMarker(Ch.Name) then
    Result := 'Series'
  else if ContainsText(LowerUrl, '/movie/') or EndsText('.mp4', LowerUrl) or
          EndsText('.mkv', LowerUrl) or EndsText('.avi', LowerUrl) or
          ContainsText(LowerGroup, 'vod') or ContainsText(LowerGroup, 'movie') then
    Result := 'Movies / VOD'
  else
    Result := 'Live TV';
  Ch.MediaKind := Result;
end;

procedure TFrmIPTV.RebuildCategories(FirstIndex: Integer);
var
  Ch: TIPTVChannel;
  I, FavCount, LiveCount, VodCount, SeriesCount: Integer;
  Kind: string;
  CatMap: TDictionary<string, Integer>;
  GroupCount: Integer;
  HasVodCats, HasSeriesCats: Boolean;
  PreviousCategory: NativeInt;
  PreviousGroup: string;
  RunKind, RunGroup: string;
  RunCount: Integer;

  // Titles of one group stand together: they are counted as one.
  procedure EndRun;
  begin
    if (RunCount=0) or (RunGroup='') then begin RunCount := 0; Exit; end;
    CatMap.TryGetValue(RunGroup, GroupCount);
    CatMap.AddOrSetValue(RunGroup, GroupCount + RunCount);
    var Key := RunKind + #9 + RunGroup;
    FSectionGroups.TryGetValue(Key, GroupCount);
    FSectionGroups.AddOrSetValue(Key, GroupCount + RunCount);
    RunCount := 0;
  end;

begin
  RefreshChannelPolicy;
  if FIndexedAvailable and (FIndexedScope=CurrentSourceKey) then
  begin RebuildIndexedCategories; Exit; end;
  if FPolicyDirty then FirstIndex := 0;
  PreviousCategory := 2;
  if lstCategories.ItemIndex>=0 then
    PreviousCategory := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
  if (PreviousCategory>=6) and (PreviousCategory-6<FCategories.Count) then
    PreviousGroup := FCategories[PreviousCategory-6];
  // The category flyout mirrors these rows; its timer resyncs it instead.
  if FirstIndex = 0 then
    if FFlyoutCategoryMode then FFlyoutCatSig := '' else CloseChannelFlyout(nil);
  if Assigned(FLibraryCount) then FLibraryCount.Caption := FormatFloat('#,##0', FChannels.Count);
  if FirstIndex = 0 then FSectionGroups.Clear;
  FavCount := 0;
  LiveCount := 0;
  VodCount := 0;
  SeriesCount := 0;
  RunCount := 0;
  CatMap := TDictionary<string, Integer>.Create(TIStringComparer.Ordinal);
  try
    if FirstIndex > 0 then
    begin
      FavCount := FCatalogFavorites;
      LiveCount := FCatalogLive;
      VodCount := FCatalogMovies;
      SeriesCount := FCatalogSeries;
      for I := 0 to FCategories.Count - 1 do
        CatMap.AddOrSetValue(FCategories[I], NativeInt(FCategories.Objects[I]));
    end;
    FCategories.Clear;
    for I := FirstIndex to FChannels.Count - 1 do
    begin
      Ch := FChannels[I];
      if not ChannelPermitted(Ch) then Continue;
      if Ch.IsFavorite then Inc(FavCount);
      Kind := ClassifyMediaKind(Ch);
      if Kind = 'Series' then Inc(SeriesCount)
      else if Kind = 'Movies / VOD' then Inc(VodCount)
      else Inc(LiveCount);
      if (RunCount=0) or (Ch.Group<>RunGroup) or (Kind<>RunKind) then
      begin EndRun; RunKind := Kind; RunGroup := Ch.Group; end;
      Inc(RunCount);
    end;
    EndRun;
    FCatalogFavorites := FavCount;
    FCatalogLive := LiveCount;
    FCatalogMovies := VodCount;
    FCatalogSeries := SeriesCount;
    HasVodCats := False;
    HasSeriesCats := False;
    if Assigned(FStalkerCatIDs) then
      for var Pair in FStalkerCatIDs do
      begin
        var Tab := Pos(#9, Pair.Key);
        if Tab > 0 then
        begin
          var K := Copy(Pair.Key, 1, Tab - 1);
          var G := Copy(Pair.Key, Tab + 1, MaxInt);
          if not FChannelPolicy.MayAccessCached(K+#0+Pair.Value) then Continue;
          if not FSectionGroups.ContainsKey(Pair.Key) then FSectionGroups.AddOrSetValue(Pair.Key,0);
          if K = 'Movies / VOD' then HasVodCats := True
          else if K = 'Series' then HasSeriesCats := True;
          if not CatMap.ContainsKey(G) then CatMap.AddOrSetValue(G, 0);
        end;
      end;
    for var Group in CatMap do
      FCategories.AddObject(Group.Key, TObject(NativeInt(Group.Value)));
    FCategories.Sort;
  finally
    CatMap.Free;
  end;

  lstCategories.Items.BeginUpdate;
  try
    lstCategories.Items.Clear;
    lstCategories.Items.AddObject(Format(Translate('Favorites (%d)'), [FavCount]), TObject(1));
    lstCategories.Items.AddObject(Format(Translate('All Channels (%d)'), [LiveCount+VodCount+SeriesCount]), TObject(2));
    if LiveCount > 0 then lstCategories.Items.AddObject(Format(Translate('Live TV (%d)'), [LiveCount]), TObject(3));
    if (VodCount > 0) or HasVodCats then lstCategories.Items.AddObject(StalkerCountCaption('Movies / VOD','',Translate('Movies / VOD'),VodCount), TObject(4));
    if (SeriesCount > 0) or HasSeriesCats then lstCategories.Items.AddObject(StalkerCountCaption('Series','',Translate('Series'),SeriesCount), TObject(5));
    for I := 0 to FCategories.Count - 1 do
    begin
      var CatName := FCategories[I];
      var CatCount := NativeInt(FCategories.Objects[I]);
      // A provider group may have the same caption as a built-in category.
      // Keep it when it represents a distinct subset of the catalog.
      var BuiltInKind := '';
      var BuiltInCount := 0;
      if SameText(CatName, 'Live TV') or SameText(CatName, Translate('Live TV')) then
      begin
        BuiltInKind := 'Live TV';
        BuiltInCount := LiveCount;
      end
      else if SameText(CatName, 'Series') or SameText(CatName, Translate('Series')) then
      begin
        BuiltInKind := 'Series';
        BuiltInCount := SeriesCount;
      end
      else if SameText(CatName, 'Movies / VOD') or SameText(CatName, Translate('Movies / VOD')) then
      begin
        BuiltInKind := 'Movies / VOD';
        BuiltInCount := VodCount;
      end;
      if (BuiltInKind <> '') and (CatCount = BuiltInCount) then
      begin
        FSectionGroups.TryGetValue(BuiltInKind + #9 + CatName, GroupCount);
        if GroupCount = CatCount then Continue;
      end;
      lstCategories.Items.AddObject(Format('%s (%d)', [CatName, CatCount]), TObject(NativeInt(I + 6)));
    end;
  finally
    lstCategories.Items.EndUpdate;
    lstCategories.UpdateScroll;
  end;

  if PreviousGroup<>'' then
  begin
    var GroupIndex := FCategories.IndexOf(PreviousGroup);
    if GroupIndex>=0 then PreviousCategory := GroupIndex+6
    else PreviousCategory := 2;
  end;
  var RestoreIndex := lstCategories.Items.IndexOfObject(TObject(PreviousCategory));
  if (RestoreIndex<0) or ((PreviousCategory=2) and (FSection in [1,2,3])) then
  begin
    var SectionIndex := lstCategories.Items.IndexOfObject(TObject(NativeInt(FSection+2)));
    if (FSection in [1,2,3]) and (SectionIndex>=0) then RestoreIndex := SectionIndex;
  end;
  if RestoreIndex<0 then RestoreIndex := lstCategories.Items.IndexOfObject(TObject(2));
  lstCategories.ItemIndex := RestoreIndex;
  if Assigned(FVisibleCategories) then FindCategory(nil);
  if Assigned(FStudioSurface) then FStudioSurface.CatalogChanged;
end;

function TFrmIPTV.RecentRank(Channel: TIPTVChannel): Integer;
begin
  if Channel.HistoryKey = '' then
    Channel.HistoryKey := THashSHA2.GetHashString(Channel.StreamUrl);
  Result := FRecentChannels.IndexOf(Channel.HistoryKey);
  if Result < 0 then Result := MaxInt;
end;

procedure TFrmIPTV.FilterChannels(FirstIndex: Integer);
var
  I: Integer;
  Ch: TIPTVChannel;
  SearchQuery: string;
  Category: NativeInt;
  MatchesCat, MatchesSearch: Boolean;
begin
  RefreshChannelPolicy;
  if Assigned(FChannelFlyout) and FChannelFlyout.Visible then FilterFlyout(nil);
  if StartIndexedView then Exit;
  var WasVirtual := FFilteredChannels.Virtual;
  if WasVirtual then ResetIndexedView;
  var PolicyChanged := FPolicyDirty;
  if FPolicyDirty then FirstIndex := 0;
  Category := 2;
  if lstCategories.ItemIndex >= 0 then
    Category := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);

  SearchQuery := LowerCase(Trim(edtSearch.Text));
  UpdateLibraryFilterMode;

  var SortMode := 0;
  if Assigned(FSort) then SortMode := FSort.ItemIndex;
  // A rebuild of the same view (next Stalker page, metadata, favorites) keeps
  // the user's scroll position; only a different view starts at the top.
  var QualityMode := -1;
  if Assigned(FQuality) then QualityMode := FQuality.ItemIndex;
  var ViewKey := Format('%d|%d|%d|%d|%s|%s', [FSection, Category, SortMode, QualityMode,
    BoolToStr(FRadioOnly, True), SearchQuery]);
  var ScrollAnchor: TIPTVChannel := nil;
  var AnchorFallback := 0;
  var AnchorKey := '';
  if (FirstIndex = 0) and not PolicyChanged and not WasVirtual and (ViewKey = FFilterViewKey) and
     Assigned(FStudioSurface) and (FStudioSurface.FFirstItem > 0) and
     (FStudioSurface.FFirstItem < FFilteredChannels.Count) then
  begin
    ScrollAnchor := FFilteredChannels[FStudioSurface.FFirstItem];
    AnchorFallback := FStudioSurface.FFirstItem;
    AnchorKey := ScrollAnchorKey(ScrollAnchor);
  end;
  FFilterViewKey := ViewKey;
  var StalkerView := (FSection in [2,3]) and (FStalkerPortal<>'') and (FStalkerMAC<>'');
  var QueryKey := '';
  var QueryOrder: TList<string> := nil;
  var StartIndex := FirstIndex;
  var EndIndex := FChannels.Count-1;
  if StalkerView then
  begin
    QueryKey := ActiveStalkerPageKey;
    FStalkerPageOrder.TryGetValue(QueryKey,QueryOrder);
    StartIndex := 0;
    EndIndex := -1;
    if Assigned(QueryOrder) then EndIndex := QueryOrder.Count-1;
  end;
  if (FirstIndex=0) or StalkerView then FFilteredChannels.Clear;
  for I := StartIndex to EndIndex do
  begin
    if StalkerView then
    begin
      if not FStalkerTitleIDs.TryGetValue(QueryOrder[I],Ch) then Continue;
      MatchesCat := True;
    end
    else
    begin
      Ch := FChannels[I];
    case Category of
      1: MatchesCat := Ch.IsFavorite;
      2: MatchesCat := True;
      3: MatchesCat := SameText(ClassifyMediaKind(Ch), 'Live TV');
      4: MatchesCat := SameText(ClassifyMediaKind(Ch), 'Movies / VOD');
      5: MatchesCat := SameText(ClassifyMediaKind(Ch), 'Series');
    else
      MatchesCat := (Category >= 6) and (Category - 6 < FCategories.Count) and
        SameText(Ch.Group, FCategories[Category - 6]);
    end;
    if MatchesCat then
      case FSection of
        1: MatchesCat := ClassifyMediaKind(Ch) = 'Live TV';
        2: MatchesCat := ClassifyMediaKind(Ch) = 'Movies / VOD';
        3: MatchesCat := ClassifyMediaKind(Ch) = 'Series';
        4: MatchesCat := Ch.IsFavorite;
      end;
    end;

    if FRadioOnly then MatchesCat := MatchesCat and Ch.Capabilities.Radio;
    if MatchesCat and ChannelPermitted(Ch) then
    begin
      if SearchQuery = '' then
        MatchesSearch := True
      else
        MatchesSearch := (Pos(SearchQuery, LowerCase(Ch.Name)) > 0) or
                         (Pos(SearchQuery, LowerCase(Ch.Group)) > 0);

      var MatchesFilter := (FQuality = nil) or (FQuality.ItemIndex <= 0);
      if MatchesSearch and not MatchesFilter then
      begin
        if FRatingMode then MatchesFilter := Ch.Rating >= 9 - FQuality.ItemIndex
        else MatchesFilter := Ch.QualityRank = 6 - FQuality.ItemIndex;
      end;
      if MatchesSearch and MatchesFilter then
      begin
        if (FirstIndex = 0) or StalkerView or (SortMode <= 0) then FFilteredChannels.Add(Ch)
        else
        begin
          var LowIndex := 0;
          var HighIndex := FFilteredChannels.Count;
          while LowIndex < HighIndex do
          begin
            var Middle := LowIndex + (HighIndex - LowIndex) div 2;
            var Other := FFilteredChannels[Middle];
            var Order: Integer;
            case SortMode of
              2: Order := CompareChannelNames(PChar(Other.Name), PChar(Ch.Name));
              3: if FRatingMode then Order := CompareValue(Other.Rating, Ch.Rating)
                 else Order := Other.QualityRank - Ch.QualityRank;
            else
              Order := CompareChannelNames(PChar(Ch.Name), PChar(Other.Name));
            end;
            if Order < 0 then HighIndex := Middle else LowIndex := Middle + 1;
          end;
          FFilteredChannels.Insert(LowIndex, Ch);
        end;
      end;
    end;
  end;
  FHomeHistoryDirty := False;
  FHomeHistory := not FCatalogPreview and (FChannels.Count > 0) and (FSection = 0) and
    (Category = 2) and (SearchQuery = '') and
    ((FQuality = nil) or (FQuality.ItemIndex <= 0));
  var PrevFeatured := FFeaturedChannel;
  FFeaturedChannel := nil;
  var ShowPreviewChannels := False;
  if FHomeHistory then
  begin
    var HomeItems := TList<TIPTVChannel>.Create;
    var RecentMap := TDictionary<string, Integer>.Create;
    try
      for I := 0 to FRecentChannels.Count - 1 do
        if not RecentMap.ContainsKey(FRecentChannels[I]) then
          RecentMap.Add(FRecentChannels[I], I);
      var BestRank := MaxInt;
      for Ch in FFilteredChannels do
      begin
        var Rank := MaxInt;
        if RecentMap.Count > 0 then
        begin
          if Ch.HistoryKey = '' then
            Ch.HistoryKey := THashSHA2.GetHashString(Ch.StreamUrl);
          if not RecentMap.TryGetValue(Ch.HistoryKey, Rank) then
            Rank := MaxInt;
        end;
        if Rank < BestRank then
        begin
          BestRank := Rank;
          FFeaturedChannel := Ch;
        end;

        if (FHomeFavoritesOnly and Ch.IsFavorite) or
           (not FHomeFavoritesOnly and (Rank <> MaxInt)) then
          HomeItems.Add(Ch);
      end;
      // What was watched last stays on top while the favourites are shown.
      if FHomeFavoritesOnly then
      begin
        FFeaturedChannel := PrevFeatured;
        BestRank := MaxInt;
        if (PrevFeatured = nil) and (RecentMap.Count > 0) then
          for Ch in FChannels do
          begin
            if Ch.HistoryKey = '' then Ch.HistoryKey := THashSHA2.GetHashString(Ch.StreamUrl);
            var Rank: Integer;
            if RecentMap.TryGetValue(Ch.HistoryKey, Rank) and (Rank < BestRank) then
            begin
              BestRank := Rank;
              FFeaturedChannel := Ch;
            end;
          end;
      end;
      if RecentMap.Count > 0 then
        HomeItems.Sort(TComparer<TIPTVChannel>.Construct(
          function(const Left, Right: TIPTVChannel): Integer
          var
            LRank, RRank: Integer;
          begin
            if not RecentMap.TryGetValue(Left.HistoryKey, LRank) then LRank := MaxInt;
            if not RecentMap.TryGetValue(Right.HistoryKey, RRank) then RRank := MaxInt;
            Result := CompareValue(LRank, RRank);
          end));
      ShowPreviewChannels := FKeepPreviewChannels and not FHomeFavoritesOnly and (FStudioSurface = nil);
      if not ShowPreviewChannels then
      begin
        FFilteredChannels.Clear;
        FFilteredChannels.AddRange(HomeItems);
      end;
    finally
      RecentMap.Free;
      HomeItems.Free;
    end;
  end;

  // While the first channels arrive Home offers them on their own shelf; they
  // are never passed off as something already watched.
  if (FSection = 0) and not FHomeHistory and Assigned(FStudioSurface) and (Category = 2) and (SearchQuery = '') and
     ((FQuality = nil) or (FQuality.ItemIndex <= 0)) then FFilteredChannels.Clear;
  if FHomeHistory and (FFeaturedChannel=nil) then FFeaturedChannel := KeptFeature;

  if ((FirstIndex = 0) or StalkerView) and (SortMode > 0) and (FFilteredChannels.Count > 1) then
  begin
    var OriginalOrder := TDictionary<TIPTVChannel, Integer>.Create(FFilteredChannels.Count);
    try
      for var Index := 0 to FFilteredChannels.Count - 1 do
        OriginalOrder.AddOrSetValue(FFilteredChannels[Index], Index);
      FFilteredChannels.Sort(TComparer<TIPTVChannel>.Construct(
        function(const Left, Right: TIPTVChannel): Integer
        begin
          if SortMode = 3 then
          begin
            if FRatingMode then Result := CompareValue(Right.Rating, Left.Rating)
            else Result := Right.QualityRank - Left.QualityRank;
          end
          else if SortMode = 2 then Result := CompareChannelNames(PChar(Right.Name), PChar(Left.Name))
          else Result := CompareChannelNames(PChar(Left.Name), PChar(Right.Name));
          if Result = 0 then Result := OriginalOrder[Left] - OriginalOrder[Right];
        end));
    finally
      OriginalOrder.Free;
    end;
  end;

  if Assigned(FVisibleCategories) then
    FVisibleCategories.ItemIndex := FVisibleCategories.Items.IndexOfObject(TObject(Category));
  FLastAppliedSection := FSection;
  FLastAppliedCatIndex := lstCategories.ItemIndex;

  var CountLabel := Translate('%d Channels');
  if FSection = 2 then
  begin
    CountLabel := Translate('%d Movies');
    if PlayerIsArabic then CountLabel := '%d ' + #$0641#$064A#$0644#$0645;
  end
  else if FSection = 3 then
  begin
    CountLabel := Translate('%d Series entries');
    if PlayerIsArabic then CountLabel := '%d ' + #$0645#$0633#$0644#$0633#$0644;
  end;
  var VisibleCount := FFilteredChannels.Count;
  if FHomeHistory then VisibleCount := FChannels.Count;
  if (SearchQuery = '') and ((FQuality = nil) or (FQuality.ItemIndex <= 0)) then
  begin
    if StalkerView then
    begin
      var QueryTotal: Integer;
      if (VisibleCount>0) and FStalkerPageTotals.TryGetValue(QueryKey,QueryTotal) and
         (QueryTotal>=VisibleCount) then VisibleCount := QueryTotal;
    end
    else
    begin
      if (FSection = 2) and (Category in [2, 4]) and (FPortalMovieTotal > 0) then
        VisibleCount := FPortalMovieTotal;
      if (FSection = 3) and (Category in [2, 5]) and (FPortalSeriesTotal > 0) then
        VisibleCount := FPortalSeriesTotal;
    end;
  end;
  if (VisibleCount = 1) and PlayerIsEnglish then
    case FSection of
      2: CountLabel := '%d Movie';
      3: CountLabel := '%d Series entry';
    else CountLabel := '%d Channel';
    end;
  lblChannelCount.Caption := Format(CountLabel, [VisibleCount]);
  FResultNumber.Caption := FormatFloat('#,##0', VisibleCount);
  FResultUnit.Caption := Trim(StringReplace(CountLabel, '%d', '', []));
  lblChannelCount.Visible := FCatalogPreview;
  FResultBadge.Visible := not FCatalogPreview;
  FResultUnit.Visible := not FCatalogPreview;
  if (FSection = 0) and Assigned(FChannelHeading) then
    FChannelHeading.Caption := FLibrarySections[0].Caption;

  if FCatalogPreview then lblChannelCount.Caption := lblChannelCount.Caption + '  ·  ' + Translate('Loading...');
  if StalkerView and (FFilteredChannels.Count=0) and
     (SearchQuery='') and ((FQuality=nil) or (FQuality.ItemIndex<=0)) then
  begin
    var QueryState := spsIdle;
    FStalkerPageStates.TryGetValue(QueryKey,QueryState);
    if QueryState<>spsReady then
    begin
      if QueryState=spsFailed then lblChannelCount.Caption := Translate('Connection failed')
      else lblChannelCount.Caption := Translate('Loading...');
      lblChannelCount.Show;
      FResultBadge.Hide;
      FResultUnit.Hide;
    end;
  end;
  LayoutResultCount;
  var AnchorIndex := -1;
  if ScrollAnchor <> nil then AnchorIndex := FindScrollAnchor(ScrollAnchor, AnchorKey, AnchorFallback);
  var ResetView := (FirstIndex = 0) and (AnchorIndex < 0);
  if Assigned(FChannelCard) then FChannelCard.DisableAlign;
  try
    lstChannels.Count := FFilteredChannels.Count;
    if (lstChannels.Count > 0) and (ResetView or (lstChannels.ItemIndex < 0) or
       (lstChannels.ItemIndex >= lstChannels.Count)) then
      lstChannels.ItemIndex := 0;
    if lstChannels.Visible then
    begin
      if ResetView and (lstChannels.Count > 0) and (lstChannels.TopIndex <> 0) then
        lstChannels.TopIndex := 0;
      lstChannels.UpdateScroll;
      lstChannels.Invalidate;
    end;

    if Assigned(FHomeHero) then
    begin
      var WasHeroVis := FHomeHero.Visible;
      var WasHomeVis := FRecentTab.Visible;
      var WasEmptyVis := FHomeEmpty.Visible;
      FHomeHero.Visible := FHomeHistory and Assigned(FFeaturedChannel);
      FRecentTab.Visible := FHomeHistory;
      FFavoriteTab.Visible := FHomeHistory;
      FHeroPlay.Visible := Assigned(FFeaturedChannel);
      FHeroArt.Visible := Assigned(FFeaturedChannel);
      if FHeroArt.Visible and (PrevFeatured <> FFeaturedChannel) then FHeroArt.Invalidate;
      FHomeEmpty.Visible := FHomeHistory and (FFilteredChannels.Count = 0);
      if FHomeFavoritesOnly then FHomeEmpty.Caption := Translate('No favorites yet')
      else FHomeEmpty.Caption := Translate('No recently viewed channels');
      FRecentTab.IsAccent := not FHomeFavoritesOnly;
      FFavoriteTab.IsAccent := FHomeFavoritesOnly;
      if (WasHeroVis <> FHomeHero.Visible) or (WasHomeVis <> FRecentTab.Visible) then
        LayoutStudio(nil);
      if Assigned(FFeaturedChannel) then FHeroTitle.Caption := FFeaturedChannel.Name
      else FHeroTitle.Caption := Translate('No recently viewed channels');
      UpdateFeaturedDetails;
      var ContentTop := 75;
      if FHomeHistory then
      begin
        if Assigned(FFeaturedChannel) then ContentTop := 234 else ContentTop := 114;
        if FHomeEmpty.Visible then Inc(ContentTop, 52);
      end;
      var NewTop := MulDiv(ContentTop, CurrentPPI, 96);
      if FLibraryGrid.Margins.Top <> NewTop then FLibraryGrid.Margins.Top := NewTop;
      if lstChannels.Margins.Top <> NewTop then lstChannels.Margins.Top := NewTop;
      if FHomeHistory and ((not WasHomeVis) or (not WasHeroVis and FHomeHero.Visible)) then
      begin
        FHomeHero.BringToFront;
        FRecentTab.BringToFront;
        FFavoriteTab.BringToFront;
      end;
      if FHomeEmpty.Visible and not WasEmptyVis then
        FHomeEmpty.BringToFront;
    end;
    UpdateChannelInfoPanel;
  finally
    if Assigned(FChannelCard) then FChannelCard.EnableAlign;
  end;
  if Assigned(FLibraryGrid) and FLibraryGrid.Visible then
  begin
    if ResetView and (FLibraryGrid.TopRow <> 0) then
      FLibraryGrid.TopRow := 0;
    LayoutLibrary;
    FLibraryGrid.Invalidate;
  end;
  if Assigned(FStudioSurface) then
  begin
    if AnchorIndex >= 0 then FStudioSurface.FFirstItem := AnchorIndex;
    FStudioSurface.CatalogChanged(ResetView);
  end;
  if StalkerView then TraceStalkerView(QueryKey);
end;

procedure TFrmIPTV.UpdateSidebarProfile;
begin
  var Kind := 'Xtream';
  if rbStalkerMac.Checked then Kind := 'StalkerMac'
  else if rbM3UUrl.Checked then Kind := 'M3UUrl'
  else if rbLocalFile.Checked then Kind := 'LocalFile'
  else if rbDemo.Checked then Kind := 'Demo';
  var ID := THashSHA2.GetHashString(Kind + #10 + Trim(edtServerUrl.Text) +
    #10 + Trim(edtUsernameOrMac.Text));
  var Store := TAppSettings.Create(GetIniPath);
  try
    var Name := Store.ReadString('Profiles', ID, '');
    FSwitchProfile.Caption := 'Profile';
    if PlayerIsArabic then FSwitchProfile.Caption :=
      #$0627#$0644#$0645#$0644#$0641#$0020#$0627#$0644#$0634#$062E#$0635#$064A;
    if Name <> '' then FSwitchProfile.Caption := Name;
    var Path := Store.ReadString('Profile_' + ID, 'AvatarPath', '');
    FreeAndNil(FProfileImage);
    if FileExists(Path) then
    begin
      FProfileImage := TGPImage.Create(Path);
      if (FProfileImage.GetLastStatus <> Ok) or (FProfileImage.GetWidth = 0) or
         (FProfileImage.GetHeight = 0) then FreeAndNil(FProfileImage);
    end;
    FSwitchProfile.IconKind := ikProfile;
    FProfilePicture.Invalidate;
    // Window title names the connected source and account, e.g.
    // "Xtream Codes · Home (john)". MAC addresses and
    // passwords never appear in it.
    var Source, Account: string;
    var Host := '';
    try Host := TURI.Create(Trim(edtServerUrl.Text)).Host; except Host := ''; end;
    if Kind = 'StalkerMac' then begin Source := 'Stalker'; Account := Name; if Account = '' then Account := Host; end
    else if Kind = 'M3UUrl' then begin Source := 'M3U'; Account := Name; if Account = '' then Account := Host; end
    else if Kind = 'LocalFile' then begin Source := Translate('Local playlist'); Account := Name; if Account = '' then Account := ExtractFileName(Trim(edtServerUrl.Text)); end
    else if Kind = 'Demo' then begin Source := Translate('Playback samples'); Account := ''; end
    else
    begin
      Source := 'Xtream Codes';
      var User := Trim(edtUsernameOrMac.Text);
      Account := Name;
      if Account = '' then Account := User
      else if (User <> '') and not SameText(User, Name) then Account := Name + ' (' + User + ')';
    end;
    // Before a source is open the window carries a general name; once one is
    // open the title is that source alone (owner request), e.g. "M3U · host".
    var Title := Translate('Streaming Services');
    if (FChannels.Count > 0) or (FCachePreparing and not pnlWelcomeHub.Visible) or (FIndexedAvailable and (FIndexedScope = CurrentSourceKey)) or
       (FFilteredChannels.Virtual and (FIndexedCount.CachedCount > 0)) then
    begin
      Title := Source;
      if Account <> '' then Title := Title + ' · ' + Account;
    end;
    if Caption <> Title then Caption := Title;
  finally
    Store.Free;
  end;
end;

procedure TFrmIPTV.PaintSidebarProfile(Sender: TObject);
begin
  if FProfileImage = nil then Exit;
  var D: Single := Min(FProfilePicture.Width, FProfilePicture.Height);
  var G := TGPGraphics.Create(FProfilePicture.Canvas.Handle);
  var Path := TGPGraphicsPath.Create;
  var Brush := TGPTextureBrush.Create(FProfileImage, WrapModeClamp);
  try
    var Scale := Max(D / FProfileImage.GetWidth, D / FProfileImage.GetHeight);
    Brush.ScaleTransform(Scale, Scale);
    Brush.TranslateTransform((D - FProfileImage.GetWidth * Scale) / 2,
      (D - FProfileImage.GetHeight * Scale) / 2, MatrixOrderAppend);
    Path.AddEllipse(0, 0, D, D);
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.FillPath(Brush, Path);
  finally
    Brush.Free;
    Path.Free;
    G.Free;
  end;
end;

procedure TFrmIPTV.ToggleChannelFlyout(Sender: TObject);
begin
  var Section := TControl(Sender).Tag;
  var WasOpen := FChannelFlyout.Visible and (FChannelFlyout.Tag = Section);
  CloseChannelFlyout(nil);
  if WasOpen then Exit;
  // The arrow lists that section's categories (with their count tags), so the
  // section must be the active one: its categories are the rail's rows.
  if (Section <> FSection) and (Section in [1, 2, 3]) then
    ChangeLibrarySection(FLibrarySections[Section]);
  FFlyoutCategoryMode := Section in [1, 2, 3];
  FChannelFlyout.Tag := Section;
  FSectionArrows[Section].IsActive := True;
  FChannelFlyoutTitle.Caption := FLibrarySections[Section].Caption;
  if Section = 1 then FChannelFlyoutTitle.Caption := Translate('All Channels');
  FChannelFlyout.Show;
  FilterFlyout(nil);
  LayoutStudio(nil);
  FChannelFlyout.BringToFront;
  if FChannelFlyoutList.CanFocus then FChannelFlyoutList.SetFocus;
end;

procedure TFrmIPTV.ArrowMouseEnter(Sender: TObject);
begin
  FLibrarySections[TControl(Sender).Tag].NavigationAuxHover := True;
end;

procedure TFrmIPTV.ArrowMouseLeave(Sender: TObject);
begin
  FLibrarySections[TControl(Sender).Tag].NavigationAuxHover := False;
end;

procedure RoundedIPTVPath(Path: TGPGraphicsPath; const Bounds: TRect; Diameter: Integer);
begin
  Diameter := Min(Diameter, Min(Bounds.Width, Bounds.Height));
  if Diameter <= 1 then Exit;
  var L: Single := Bounds.Left - 0.5;
  var T: Single := Bounds.Top - 0.5;
  var R: Single := Bounds.Right - 0.5;
  var B: Single := Bounds.Bottom - 0.5;
  var D: Single := Diameter;
  Path.AddArc(L, T, D, D, 180, 90);
  Path.AddArc(R-D, T, D, D, 270, 90);
  Path.AddArc(R-D, B-D, D, D, 0, 90);
  Path.AddArc(L, B-D, D, D, 90, 90);
  Path.CloseFigure;
end;

procedure FillRoundedIPTV(G: TGPGraphics; const Bounds: TRect;
  Diameter: Integer; Color: TColor);
begin
  var Path := TGPGraphicsPath.Create;
  var Brush := TGPSolidBrush.Create(MakeGDIColor(Color));
  try
    RoundedIPTVPath(Path, Bounds, Diameter);
    G.FillPath(Brush, Path);
  finally
    Brush.Free;
    Path.Free;
  end;
end;

procedure TFrmIPTV.DrawFlyoutChannel(Control: TWinControl; Index: Integer;
  Rect: TRect; State: TOwnerDrawState);
begin
  if FFlyoutCategoryMode then
  begin
    DrawFlyoutCategory(Index, Rect, State);
    Exit;
  end;
  if (Index < 0) or (Index >= FFlyoutChannels.Count) then Exit;
  var Canvas := FChannelFlyoutList.Canvas;
  Canvas.Brush.Color := FLibraryRail.CardColor;
  Canvas.FillRect(Rect);
  var Row := Rect;
  InflateRect(Row, -2, -2);
  InflateRect(Rect, -9, 0);
  var Channel := FFlyoutChannels[Index];
  var Badge := Channel.QualityLabel;
  var BadgeRect := TRect.Empty;
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    if (odSelected in State) or (Index = FFlyoutHotIndex) then
      FillRoundedIPTV(G, Row, MulDiv(12, CurrentPPI, 96), IfThen(odSelected in State, SelectedFill, DP_COLOR_HOVER));
    if Badge <> '' then
    begin
      var BadgeWidth := MulDiv(38, CurrentPPI, 96);
      var BadgeHeight := MulDiv(20, CurrentPPI, 96);
      var BadgeX := Rect.Right - BadgeWidth;
      if PlayerIsArabic then BadgeX := Rect.Left;
      var BadgeY := Rect.Top + (Rect.Height - BadgeHeight) div 2;
      BadgeRect := System.Types.Rect(BadgeX, BadgeY, BadgeX + BadgeWidth, BadgeY + BadgeHeight);
      FillRoundedIPTV(G, BadgeRect, BadgeHeight, DP_COLOR_ELEVATED);
      if PlayerIsArabic then Inc(Rect.Left, BadgeWidth + 6) else Dec(Rect.Right, BadgeWidth + 6);
    end;
  finally
    G.Free;
  end;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Color := DP_COLOR_MUTED;
  if Badge <> '' then
    DrawText(Canvas.Handle, PChar(Badge), Length(Badge), BadgeRect,
      DT_CENTER or DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX);
  var Flags := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
  if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
  Canvas.Font.Color := DP_COLOR_TEXT;
  DrawText(Canvas.Handle, PChar(Channel.Name), Length(Channel.Name), Rect, Flags);
  Canvas.Brush.Style := bsSolid;
end;

procedure TFrmIPTV.DrawFlyoutCategory(Index:Integer;Rect:TRect;State:TOwnerDrawState);
begin
  var Canvas:=FChannelFlyoutList.Canvas;
  var BaseSize:=Canvas.Font.Size;
  Canvas.Brush.Color:=FLibraryRail.CardColor;
  Canvas.FillRect(Rect);
  // Painting into the shared row buffer: read only cached rows here. A
  // message to another VCL window would run FreeMemoryContexts and drop the
  // buffer bitmap mid-paint (the row would come out blank).
  if (Index<0) or (Index>=Length(FFlyoutCatText)) then Exit;
  var Value:=FFlyoutCatText[Index];
  var CountLabel:='';
  var Paren:=LastDelimiter('(',Value);
  if (Paren>1) and Value.EndsWith(')') then
  begin
    CountLabel:=Copy(Value,Paren+1,Length(Value)-Paren-1);
    if IsCatalogCountSuffix(CountLabel) then Value:=TrimRight(Copy(Value,1,Paren-1))
    else CountLabel:='';
  end;
  var Box:=Rect;
  InflateRect(Box,-2,-2);
  InflateRect(Rect,-9,0);
  var BadgeRect:=TRect.Empty;
  var G:=TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    if Index=FFlyoutCatCurrent then
      FillRoundedIPTV(G,Box,MulDiv(12,CurrentPPI,96),SelectedFill)
    else if (odSelected in State) or (Index=FFlyoutHotIndex) then
      FillRoundedIPTV(G,Box,MulDiv(12,CurrentPPI,96),DP_COLOR_ELEVATED);
    if CountLabel<>'' then
    begin
      Canvas.Font.Size:=Max(7,BaseSize-1);
      var BadgeWidth:=Max(MulDiv(28,CurrentPPI,96),Canvas.TextWidth(CountLabel)+MulDiv(14,CurrentPPI,96));
      var BadgeHeight:=MulDiv(20,CurrentPPI,96);
      var BadgeX:=Rect.Right-BadgeWidth;
      if PlayerIsArabic then BadgeX:=Rect.Left;
      var BadgeY:=Rect.Top+(Rect.Height-BadgeHeight) div 2;
      BadgeRect:=System.Types.Rect(BadgeX,BadgeY,BadgeX+BadgeWidth,BadgeY+BadgeHeight);
      var BadgeFill:=DP_COLOR_ELEVATED;
      if (Index<>FFlyoutCatCurrent) and ((odSelected in State) or (Index=FFlyoutHotIndex)) then
        BadgeFill:=DP_COLOR_HOVER;
      FillRoundedIPTV(G,BadgeRect,BadgeHeight,BadgeFill);
      if PlayerIsArabic then Inc(Rect.Left,BadgeWidth+6) else Dec(Rect.Right,BadgeWidth+6);
    end;
  finally
    G.Free;
  end;
  Canvas.Brush.Style:=bsClear;
  if CountLabel<>'' then
  begin
    Canvas.Font.Size:=Max(7,BaseSize-1);
    Canvas.Font.Color:=DP_COLOR_MUTED;
    DrawText(Canvas.Handle,PChar(CountLabel),Length(CountLabel),BadgeRect,
      DT_CENTER or DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX);
  end;
  Canvas.Font.Size:=BaseSize;
  var Flags:=DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
  if PlayerIsArabic then Flags:=Flags or DT_RIGHT or DT_RTLREADING;
  Canvas.Font.Color:=DP_COLOR_TEXT;
  DrawText(Canvas.Handle,PChar(Value),Length(Value),Rect,Flags);
  Canvas.Brush.Style:=bsSolid;
end;

procedure TFrmIPTV.FlyoutMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
begin
  var Index := FChannelFlyoutList.ItemAtPos(Point(X, Y), True);
  if Index = FFlyoutHotIndex then Exit;
  FFlyoutHotIndex := Index;
  FChannelFlyoutList.Invalidate;
end;

procedure TFrmIPTV.FlyoutMouseLeave(Sender: TObject);
begin
  if FFlyoutHotIndex < 0 then Exit;
  FFlyoutHotIndex := -1;
  FChannelFlyoutList.Invalidate;
end;

procedure TFrmIPTV.FlyoutKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_ESCAPE: CloseChannelFlyout(nil);
    VK_RETURN: PlayFlyoutChannel(nil);
    VK_DOWN:
      begin
        if (Sender <> FFlyoutSearch) or not FChannelFlyoutList.CanFocus then Exit;
        FChannelFlyoutList.SetFocus;
      end;
  else Exit;
  end;
  Key := 0;
end;

procedure TFrmIPTV.SyncRailBounds;
begin
  if (FNavigationWidth <= 0) or not Assigned(FLibraryRail) then Exit;
  // The VCL alignment of pnlCategories moves pnlMain (alClient) in the same
  // layout transaction. The rail is NEVER switched to alLeft/alRight here.
  var HostWidth := Max(1, MulDiv(FNavigationWidth, CurrentPPI, 96));
  DisableAlign;
  try
    if pnlCategories.Width <> HostWidth then pnlCategories.Width := HostWidth;
    var L := FLibraryRail.Margins.Left;
    var T := FLibraryRail.Margins.Top;
    var W := Max(1, pnlCategories.ClientWidth - L - FLibraryRail.Margins.Right);
    var H := Max(1, pnlCategories.ClientHeight - T - FLibraryRail.Margins.Bottom);
    if (FLibraryRail.Left <> L) or (FLibraryRail.Top <> T) or
       (FLibraryRail.Width <> W) or (FLibraryRail.Height <> H) then
      FLibraryRail.SetBounds(L, T, W, H);
  finally
    EnableAlign;
  end;
end;

procedure TFrmIPTV.AlignControls(AControl: TControl; var Rect: TRect);
begin
  inherited;
  PositionStudioSurface;
end;

procedure TFrmIPTV.PositionStudioSurface;
var
  TopY, BottomY, LeftX, RightX: Integer;
begin
  if not Assigned(FStudioSurface) or not Assigned(pnlMain) or
     not Assigned(pnlCategories) then Exit;
  TopY := Min(pnlMain.Top, pnlCategories.Top);
  BottomY := Max(pnlMain.Top+pnlMain.Height,
    pnlCategories.Top+pnlCategories.Height);
  LeftX := Min(pnlMain.Left, pnlCategories.Left);
  RightX := Max(pnlMain.Left+pnlMain.Width,
    pnlCategories.Left+pnlCategories.Width);
  if (FStudioSurface.Left<>LeftX) or (FStudioSurface.Top<>TopY) or
     (FStudioSurface.Width<>RightX-LeftX) or
     (FStudioSurface.Height<>BottomY-TopY) then
    FStudioSurface.SetBounds(LeftX,TopY,Max(1,RightX-LeftX),
      Max(1,BottomY-TopY));
end;

procedure TFrmIPTV.ToggleNavigation(Sender: TObject);
begin
  if Assigned(FStudioSurface) then FStudioSurface.ToggleSidebar;
end;

function TFrmIPTV.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint): Boolean;
begin
  {$IFDEF QA_HOOK}QAWheelLog := QAWheelLog + Format(' fw%d', [WheelDelta]);{$ENDIF}
  // Route by the window that is really on screen under the pointer. The studio
  // surface paints its own category rail over the legacy list; sending the
  // wheel to that covered list scrolled nothing the viewer could see.
  var Target := WindowFromPoint(MousePos);
  if Assigned(FVisibleCategories) and FVisibleCategories.Visible and FVisibleCategories.HandleAllocated and
     (FVisibleCategories.FScroll <> nil) and FVisibleCategories.FScroll.Visible and
     ((Target = FVisibleCategories.Handle) or
      (FVisibleCategories.FScroll.HandleAllocated and (Target = FVisibleCategories.FScroll.Handle))) then
  begin
    FVisibleCategories.Perform(WM_MOUSEWHEEL, WPARAM(Word(SmallInt(WheelDelta))) shl 16, 0);
    Exit(True);
  end;
  if Assigned(FStudioSurface) and FStudioSurface.Visible and FStudioSurface.HandleAllocated and
     (Target = FStudioSurface.Handle) then
    Exit(FStudioSurface.DoMouseWheel(Shift, WheelDelta, MousePos));
  if (FNavigationOverflow > 0) and FLibraryRail.Visible and FNavigationBody.HandleAllocated and
     ((Target = FNavigationBody.Handle) or IsChild(FNavigationBody.Handle, Target)) then
  begin
    FNavigationOffset := EnsureRange(FNavigationOffset - WheelDelta div 2, 0, FNavigationOverflow);
    LayoutStudio(nil);
    Exit(True);
  end;
  Result := inherited DoMouseWheel(Shift, WheelDelta, MousePos);
end;

procedure TFrmIPTV.FindCategory(Sender: TObject);
begin
  var Query := Trim(FCategorySearch.Text);
  var Kind := '';
  case FSection of
    1: Kind := 'Live TV';
    2: Kind := 'Movies / VOD';
    3: Kind := 'Series';
  end;
  FCategoryHotIndex := -1;
  var Selected: TObject := nil;
  if lstCategories.ItemIndex >= 0 then
    Selected := lstCategories.Items.Objects[lstCategories.ItemIndex];
  // Catalog pages keep arriving while the provider loads; rebuilding the list
  // must not throw the viewer back to the top of the categories they scroll.
  var KeepTop := 0;
  if FVisibleCategories.HandleAllocated and (FVisibleCategoriesKey = IntToStr(FSection) + #9 + Query) then
    KeepTop := FVisibleCategories.TopIndex;
  FVisibleCategoriesKey := IntToStr(FSection) + #9 + Query;
  FVisibleCategories.Items.BeginUpdate;
  try
    FVisibleCategories.Items.Clear;
    for var Index := 0 to lstCategories.Items.Count - 1 do
    begin
      var ID := lstCategories.Items.Objects[Index];
      var Caption := lstCategories.Items[Index];
      if Kind <> '' then
      begin
        var GroupIndex := NativeInt(ID) - 6;
        if GroupIndex >= 0 then
        begin
          var Count: Integer;
          if not FSectionGroups.TryGetValue(Kind + #9 + FCategories[GroupIndex], Count) then Continue;
          Caption := StalkerCountCaption(Kind,FCategories[GroupIndex],FCategories[GroupIndex],
            IfThen(Count>0,Count,-1));
        end
        else if NativeInt(ID) <> FSection + 2 then Continue;
      end;
      if (Query = '') or ContainsText(Caption, Query) then
        FVisibleCategories.Items.AddObject(Caption, ID);
    end;
    FVisibleCategories.ItemIndex := FVisibleCategories.Items.IndexOfObject(Selected);
  finally
    FVisibleCategories.Items.EndUpdate;
  end;
  if (KeepTop > 0) and (FVisibleCategories.Count > 0) then
    FVisibleCategories.TopIndex := Min(KeepTop, FVisibleCategories.Count - 1);
  FVisibleCategories.UpdateScroll;
  if Sender = FCategorySearch then LayoutStudio(nil);
  if Assigned(FStudioSurface) then FStudioSurface.CatalogChanged;
end;

procedure TFrmIPTV.CategoryMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
begin
  var Index := FVisibleCategories.ItemAtPos(Point(X, Y), True);
  if Index = FCategoryHotIndex then Exit;
  FCategoryHotIndex := Index;
  FVisibleCategories.Invalidate;
end;

procedure TFrmIPTV.CategoryMouseLeave(Sender: TObject);
begin
  if FCategoryHotIndex = -1 then Exit;
  FCategoryHotIndex := -1;
  FVisibleCategories.Invalidate;
end;

procedure TFrmIPTV.ChooseVisibleCategory(Sender: TObject);
begin
  var Index := FVisibleCategories.ItemIndex;
  if Index < 0 then Exit;
  lstCategories.ItemIndex := lstCategories.Items.IndexOfObject(FVisibleCategories.Items.Objects[Index]);
  lstCategoriesClick(nil);
end;

procedure TFrmIPTV.UpdateLibraryFilterMode;
begin
  if FQuality = nil then Exit;
  var WantsRatings := FSection in [2, 3];
  if FRatingMode = WantsRatings then Exit;
  FRatingMode := WantsRatings;
  FQuality.Items.BeginUpdate;
  try
    FQuality.Items.Clear;
    if FRatingMode then
    begin
      if PlayerIsArabic then
      begin
        FQuality.Items.Add(#$0643#$0644#$0020#$0627#$0644#$062A#$0642#$064A#$064A#$0645#$0627#$062A);
        FSort.Items[3] := #$0627#$0644#$062A#$0642#$064A#$064A#$0645#$0020#$0627#$0644#$0623#$0639#$0644#$0649;
      end
      else
      begin
        FQuality.Items.Add(Translate('All ratings'));
        FSort.Items[3] := Translate('Highest rating');
      end;
      FQuality.Items.AddStrings(['8+', '7+', '6+']);
    end
    else
    begin
      if PlayerIsArabic then
      begin
        FQuality.Items.Add(#$0643#$0644#$0020#$0627#$0644#$062C#$0648#$062F#$0627#$062A);
        FSort.Items[3] := #$0627#$0644#$062C#$0648#$062F#$0629#$0020#$0627#$0644#$0623#$0639#$0644#$0649;
      end
      else
      begin
        FQuality.Items.Add(Translate('All qualities'));
        FSort.Items[3] := Translate('Highest quality');
      end;
      FQuality.Items.AddStrings(['4K', 'FHD', 'HD', 'SD']);
    end;
    FQuality.ItemIndex := 0;
    if FSort.ItemIndex = 3 then FSort.ItemIndex := 0;
  finally
    FQuality.Items.EndUpdate;
  end;
end;

procedure TFrmIPTV.ChangeLibraryFilters(Sender: TObject);
begin
  FilterChannels;
end;

procedure TFrmIPTV.ToggleSearchOverlay(Sender: TObject);
begin
  FSearchOverlay.Visible := not FSearchOverlay.Visible;
  if FSearchOverlay.Visible then
  begin
    FOverlaySearch.Text := edtSearch.Text;
    FSearchOverlay.BringToFront;
    if FOverlaySearch.CanFocus then
    begin
      FOverlaySearch.SetFocus;
      FOverlaySearch.SelectAll;
    end
    else FSearchOverlay.Visible := False;
  end
  else if edtSearch.CanFocus then edtSearch.SetFocus;
end;

procedure TFrmIPTV.OverlaySearchChange(Sender: TObject);
begin
  if FSearchOverlay.Visible and (edtSearch.Text <> FOverlaySearch.Text) then
    edtSearch.Text := FOverlaySearch.Text;
end;

procedure TFrmIPTV.ChangeLibrarySection(Sender: TObject);
begin
  ChangeLibrarySectionCore(Sender);
  if Assigned(FStudioSurface) then FStudioSurface.SectionChanged;
end;

procedure TFrmIPTV.ChangeLibrarySectionCore(Sender: TObject);
var
  TargetSection: Integer;
  TargetCatID: NativeInt;
  CatIdx: Integer;
begin
  FRadioOnly := False;
  TargetSection := TControl(Sender).Tag;
  if Assigned(FStudioSurface) and (FStudioSurface.FPageTool>=0) then FStudioSurface.CloseSeriesPane;
  CloseChannelFlyout(nil);
  begin
    FCategoriesCollapsed := not (TargetSection in [1, 2, 3]);
    FNavigationOffset := 0;
  end;
  case TargetSection of
    1: TargetCatID := 3; // Live TV
    2: TargetCatID := 4; // Movies / VOD
    3: TargetCatID := 5; // Series
    4: TargetCatID := 1; // Favorites
  else
    TargetCatID := 2;    // Home / All Channels
  end;
  CatIdx := lstCategories.Items.IndexOfObject(TObject(TargetCatID));
  if (CatIdx < 0) and (lstCategories.Items.Count > 1) then
    CatIdx := 1;
  if (TargetSection = FSection) and (lstCategories.ItemIndex = CatIdx) and
     ((FSection = 0) or FLibraryGrid.Visible) then
  begin
    LayoutStudio(nil);
    Exit;
  end;

  FSection := TargetSection;
  if FSection<>0 then FindCategory(nil); // Home shows no groups: the old ones slide away
  for var Index := 0 to High(FLibrarySections) do
    TModernVectorButton(FLibrarySections[Index]).IsActive := Index = FSection;
  if CatIdx >= 0 then lstCategories.ItemIndex := CatIdx;
  FChannelHeading.Caption := FLibrarySections[FSection].Caption;
  LayoutStudio(nil);
  FilterChannels;
  RequestSelectedStalkerPage(False);
end;

procedure TFrmIPTV.ChangeHomeShelf(Sender: TObject);
var
  WantFav: Boolean;
begin
  WantFav := Sender = FFavoriteTab;
  if WantFav = FHomeFavoritesOnly then Exit;
  FKeepPreviewChannels := False;
  FHomeFavoritesOnly := WantFav;
  FilterChannels;
end;

function TFrmIPTV.HomeProgramme(Channel: TIPTVChannel): string;
begin
  Result := '';
  if not (FHomeHistory or (FSection = 4)) or (FGuide = nil) or (Channel.TvgId = '') then Exit;
  var Programme := FGuide.GetCurrentProgram(Channel.TvgId, TTimeZone.Local.ToUniversalTime(Now));
  if Programme.HasProgram then Result := Programme.CurrentTitle;
end;

procedure TFrmIPTV.DoShow;
begin
  inherited;
  DragAcceptFiles(Handle, True);
  PollSubscriptionHealth;
  RefreshPage;
  // How far it was watched has moved on since: Home asks again, quietly.
  if (FSection = 0) and FHomeHistory and FFilteredChannels.Virtual then
  begin FIndexedQueryKey := ''; FilterChannels; end
  else if FHomeHistoryDirty and (FSection = 0) and FHomeHistory then FilterChannels
  else if Assigned(FHeroMeta) then UpdateFeaturedDetails;
end;

procedure TFrmIPTV.UpdateFeaturedDetails;
begin
  FHeroMeta.Caption := '';
  if FFeaturedChannel = nil then Exit;
  var Episode := TRegEx.Match(FFeaturedChannel.Name, '\bS(\d{1,3})\s*E(\d{1,4})\b', [roIgnoreCase]);
  var Details := '';
  if (ClassifyMediaKind(FFeaturedChannel) = 'Series') and Episode.Success then
  begin
    if PlayerIsArabic then
      Details := Format('الموسم %d · الحلقة %d', [StrToInt(Episode.Groups[1].Value), StrToInt(Episode.Groups[2].Value)])
    else
      Details := Format('Season %d · Episode %d', [StrToInt(Episode.Groups[1].Value), StrToInt(Episode.Groups[2].Value)]);
  end;
  var Remaining: Int64 := 0;
  if FFeaturedChannel.Indexed then Remaining:=FFeaturedChannel.LibraryEntry.RemainingMS
  else if Assigned(FrmMain) then Remaining := FrmMain.IPTVRemainingTime(FFeaturedChannel.HistoryKey);
  var Status := HomeProgramme(FFeaturedChannel);
  if Remaining > 0 then
  begin
    var Seconds := (Remaining + 999) div 1000;
    var Clock := Format('%d:%.2d:%.2d', [Seconds div 3600, (Seconds div 60) mod 60, Seconds mod 60]);
    if PlayerIsArabic then Status := Format('متبقّي %s', [Clock])
    else Status := Format('%s left', [Clock]);
  end;
  if (Details <> '') and (Status <> '') then Details := Details + '  ·  ';
  FHeroMeta.Caption := Details + Status;
end;

procedure TFrmIPTV.PlayFeatured(Sender: TObject);
begin
  PlayChannel(FFeaturedChannel);
end;

procedure TFrmIPTV.PaintFeaturedArt(Sender: TObject);
begin
  if FClosingForm or not Assigned(FFeaturedChannel) then Exit;
  var Logo: TGPImage := nil;
  var URL := FFeaturedChannel.LogoUrl;
  if Assigned(FLogoCache) then FLogoCache.TryGetValue(URL, Logo);
  var Edge := MulDiv(8, CurrentPPI, 96);
  var CenterX: Single := FHeroArt.Width / 2;
  var CenterY: Single := FHeroArt.Height / 2;
  var Radius: Single := Min(CenterX, CenterY) - Edge;
  if Radius <= 0 then Exit;
  var G := TGPGraphics.Create(FHeroArt.Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    var Halo := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT, 28));
    try
      G.FillEllipse(Halo, CenterX - Radius, CenterY - Radius, Radius * 2, Radius * 2);
    finally Halo.Free; end;
    if Assigned(Logo) and (Logo.GetWidth > 0) and (Logo.GetHeight > 0) then
    begin
      var Scale := Min((FHeroArt.Width - Edge * 2) / Logo.GetWidth, (Radius * 1.55) / Logo.GetHeight);
      var W := Round(Logo.GetWidth * Scale);
      var H := Round(Logo.GetHeight * Scale);
      G.DrawImage(Logo, Round(CenterX - W / 2), Round(CenterY - H / 2), W, H);
    end
    else
    begin
      EnsureChannelLogoAsync(URL);
      var Stroke := TGPPen.Create(MakeGDIColor(DP_COLOR_ACCENT), MulDiv(2, CurrentPPI, 96));
      try
        Stroke.SetLineJoin(LineJoinRound);
        G.DrawRectangle(Stroke, CenterX - Radius * 0.48, CenterY - Radius * 0.38,
          Radius * 0.96, Radius * 0.67);
        G.DrawLine(Stroke, CenterX - Radius * 0.22, CenterY + Radius * 0.48,
          CenterX + Radius * 0.22, CenterY + Radius * 0.48);
      finally Stroke.Free; end;
    end;
  finally G.Free; end;
end;

procedure TFrmIPTV.ToggleLibraryView(Sender: TObject);
begin
  FLibraryGrid.Visible := not FLibraryGrid.Visible;
  lstChannels.Visible := not FLibraryGrid.Visible;
  lstChannels.UpdateScroll;
  if Assigned(FLibraryScroll) then
  begin
    if FLibraryGrid.Visible then FLibraryScroll.BringToFront
    else FLibraryScroll.Visible := False;
  end;
  if FLibraryGrid.Visible then
  begin
    FGridToggle.IconKind := ikPlaylist;
    FGridToggle.Hint := Translate('List view');
  end
  else
  begin
    FGridToggle.IconKind := ikGrid;
    FGridToggle.Hint := Translate('Grid view');
  end;
  LayoutLibrary;
  if Assigned(FStudioSurface) then FStudioSurface.CatalogChanged;
  if FLibraryGrid.Visible and (lstChannels.ItemIndex >= 0) then
  begin
    var Index := lstChannels.ItemIndex;
    var Column := Index mod FLibraryGrid.ColCount;
    if PlayerIsArabic then Column := FLibraryGrid.ColCount - Column - 1;
    FLibraryGrid.Row := Index div FLibraryGrid.ColCount;
    FLibraryGrid.Col := Column;
  end;
end;

procedure TFrmIPTV.RememberChannel(Channel: TIPTVChannel);
begin
  if Channel.HistoryKey = '' then Channel.HistoryKey := ScopedItemKey(CurrentSourceKey,
    Channel.MediaKind,Channel.ProviderID,Channel.StreamUrl);
  if Channel.HistoryKey='' then Exit;
  var Existing := FRecentChannels.IndexOf(Channel.HistoryKey);
  if Existing >= 0 then FRecentChannels.Delete(Existing);
  FRecentChannels.Insert(0, Channel.HistoryKey);
  FHomeHistoryDirty := True;
  if FRecentChannels.Count > 24 then FRecentChannels.Delete(FRecentChannels.Count - 1);
  var History := TAppSettings.Create(GetIniPath);
  try
    History.WriteString(ViewerHistorySection,'Keys',FRecentChannels.CommaText);
  finally History.Free; end;
  // The library keeps it too: Home and the history read from there.
  var Row := EntryOfChannel(Channel);
  Row.SourceKey := CurrentSourceKey;
  Row.ItemKey := Channel.HistoryKey;
  if Row.Artwork='' then
  begin
    Row.Artwork := Channel.LogoUrl;
    if (Row.Artwork<>'') and (Length(Row.ArtworkCandidates)=0) then Row.ArtworkCandidates := [Row.Artwork];
  end;
  RememberPlayed(Row,Channel.StreamUrl,Channel.PlaybackOptions);
end;

function TFrmIPTV.LibraryStarRect(const Card: TRect): TRect;
begin
  var Size := MulDiv(26, CurrentPPI, 96);
  var Inset := MulDiv(8, CurrentPPI, 96);
  var X := Card.Right - Size - Inset;
  if PlayerIsArabic then X := Card.Left + Inset;
  Result := Rect(X, Card.Top + Inset, X + Size, Card.Top + Inset + Size);
end;

procedure TFrmIPTV.SetLibraryStarHover(const Bounds: TRect);

  procedure InvalidateStarCell(const Star: TRect);
  begin
    if IsRectEmpty(Star) then Exit;
    var Column, Row: Longint;
    FLibraryGrid.MouseToCell((Star.Left + Star.Right) div 2,
      (Star.Top + Star.Bottom) div 2, Column, Row);
    if (Column < 0) or (Row < 0) then Exit;
    var Cell := FLibraryGrid.CellRect(Column, Row);
    InvalidateRect(FLibraryGrid.Handle, @Cell, False);
  end;

begin
  if EqualRect(FLibraryStarHover, Bounds) then Exit;
  InvalidateStarCell(FLibraryStarHover);
  FLibraryStarHover := Bounds;
  InvalidateStarCell(FLibraryStarHover);
end;

procedure TFrmIPTV.LibraryMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
begin
  var Column, Row: Longint;
  FLibraryGrid.MouseToCell(X, Y, Column, Row);
  var FullTitle := '';
  if (Column >= 0) and (Row >= 0) then
  begin
    var TitleColumn := Column;
    if PlayerIsArabic then TitleColumn := FLibraryGrid.ColCount - Column - 1;
    var Index := Row * FLibraryGrid.ColCount + TitleColumn;
    var TitleCell := FLibraryGrid.CellRect(Column, Row);
    if (Index < FFilteredChannels.Count) and
       (Y >= TitleCell.Bottom - MulDiv(72, CurrentPPI, 96)) then
      FullTitle := FFilteredChannels[Index].Name;
  end;
  if FLibraryGrid.Hint <> FullTitle then
  begin
    FLibraryGrid.Hint := FullTitle;
    if FullTitle = '' then
    begin
      if Assigned(FTitleHintCard) then FTitleHintCard.Hide;
    end
    else
    begin
      if FTitleHintCard = nil then
      begin
        FTitleHintCard := TModernCardPanel.Create(Self);
        FTitleHintCard.Parent := pnlMain;
        FTitleHintCard.CornerRadius := 9;
        FTitleHintLabel := TLabel.Create(Self);
        FTitleHintLabel.Parent := FTitleHintCard;
        FTitleHintLabel.AutoSize := False;
        FTitleHintLabel.WordWrap := True;
        FTitleHintLabel.Transparent := True;
        FTitleHintLabel.ShowAccelChar := False;
      end;
      FTitleHintCard.CardColor := DP_COLOR_ELEVATED;
      FTitleHintCard.BorderColor := DP_COLOR_BORDER;
      FTitleHintLabel.Font.Name := PlayerUIFont;
      FTitleHintLabel.Font.Size := 9;
      FTitleHintLabel.Font.Color := DP_COLOR_TEXT;
      FTitleHintLabel.Caption := FullTitle;
      var Padding := MulDiv(10, CurrentPPI, 96);
      var WidthLimit := Max(1, Min(MulDiv(340, CurrentPPI, 96), pnlMain.ClientWidth - 4 * Padding));
      Canvas.Font.Assign(FTitleHintLabel.Font);
      var TextWidth := Min(WidthLimit, Canvas.TextWidth(FullTitle) + 2);
      var TextBounds := Rect(0, 0, TextWidth, 0);
      DrawText(Canvas.Handle, PChar(FullTitle), Length(FullTitle), TextBounds,
        DT_CALCRECT or DT_NOPREFIX or DT_WORDBREAK);
      var HintWidth := TextWidth + 2 * Padding;
      var HintHeight := TextBounds.Height + 2 * Padding;
      var P := pnlMain.ScreenToClient(FLibraryGrid.ClientToScreen(Point(X, Y)));
      var HintX := EnsureRange(P.X, Padding, Max(Padding, pnlMain.ClientWidth - HintWidth - Padding));
      var HintY := P.Y + Padding;
      if HintY + HintHeight > pnlMain.ClientHeight then HintY := P.Y - HintHeight - Padding;
      FTitleHintCard.SetBounds(HintX, Max(Padding, HintY), HintWidth, HintHeight);
      FTitleHintLabel.SetBounds(Padding, Padding, TextWidth, TextBounds.Height);
      FTitleHintCard.Show;
      FTitleHintCard.BringToFront;
    end;
  end;
  if (Column >= 0) and (Row >= 0) then
  begin
    var Card := FLibraryGrid.CellRect(Column, Row);
    var Pad := MulDiv(7, CurrentPPI, 96);
    InflateRect(Card, -Pad, -Pad);
    var Star := LibraryStarRect(Card);
    if PtInRect(Star, Point(X, Y)) then
    begin
      SetLibraryStarHover(Star);
      Exit;
    end;
  end;
  SetLibraryStarHover(Rect(0, 0, 0, 0));
end;

procedure TFrmIPTV.LibraryMouseLeave(Sender: TObject);
begin
  if Assigned(FTitleHintCard) then FTitleHintCard.Hide;
  FLibraryGrid.Hint := '';
  SetLibraryStarHover(Rect(0, 0, 0, 0));
end;

procedure TFrmIPTV.LibraryMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  var Column, Row: Longint;
  FLibraryGrid.MouseToCell(X, Y, Column, Row);
  if (Column < 0) or (Row < 0) then Exit;
  var Cell := FLibraryGrid.CellRect(Column, Row);
  var Pad := MulDiv(7, CurrentPPI, 96);
  InflateRect(Cell, -Pad, -Pad);
  if not PtInRect(LibraryStarRect(Cell), Point(X, Y)) then Exit;
  var CanSelect: Boolean;
  SelectLibraryCell(Sender, Column, Row, CanSelect);
  if CanSelect then btnFavClick(nil);
end;

procedure TFrmIPTV.LayoutLibrary;
begin
  if not Assigned(FLibraryGrid) or not FLibraryGrid.Visible then Exit;
  // Grid dimensions must be stable while the sidebar is interpolating. The
  // container resizes, but poster sizes and column count commit only once.
  if Assigned(FStudioSurface) and FStudioSurface.FNav.Active then Exit;
  if Assigned(FChannelCard) and (FLibraryGrid.ClientWidth <= 320) and (FChannelCard.ClientWidth > 400) then
    FChannelCard.Realign;
  var Width := Max(1, FLibraryGrid.ClientWidth - MulDiv(20, CurrentPPI, 96));
  var Columns := Max(1, Width div Max(1, MulDiv(158, CurrentPPI, 96)));
  var ColW := Max(1, Width div Columns);
  var RowHeight := 164;
  var RowH := MulDiv(RowHeight, CurrentPPI, 96);
  if FSection in [2, 3] then
    RowH := MulDiv(60, CurrentPPI, 96) + Max(1, ColW - MulDiv(14, CurrentPPI, 96)) * 3 div 2;
  var NewRows := Max(1, (FFilteredChannels.Count + Columns - 1) div Columns);
  if FLibraryGrid.ColCount <> Columns then FLibraryGrid.ColCount := Columns;
  if FLibraryGrid.DefaultColWidth <> ColW then FLibraryGrid.DefaultColWidth := ColW;
  if FLibraryGrid.DefaultRowHeight <> RowH then FLibraryGrid.DefaultRowHeight := RowH;
  if FLibraryGrid.RowCount <> NewRows then FLibraryGrid.RowCount := NewRows;
  UpdateLibraryScroll(nil);
  var AfterWidth := Max(1, FLibraryGrid.ClientWidth - MulDiv(20, CurrentPPI, 96));
  if (AfterWidth <> Width) then
  begin
    Columns := Max(1, AfterWidth div Max(1, MulDiv(158, CurrentPPI, 96)));
    ColW := Max(1, AfterWidth div Columns);
    if FSection in [2, 3] then
      FLibraryGrid.DefaultRowHeight := MulDiv(60, CurrentPPI, 96) +
        Max(1, ColW - MulDiv(14, CurrentPPI, 96)) * 3 div 2;
    NewRows := Max(1, (FFilteredChannels.Count + Columns - 1) div Columns);
    if FLibraryGrid.ColCount <> Columns then FLibraryGrid.ColCount := Columns;
    if FLibraryGrid.DefaultColWidth <> ColW then FLibraryGrid.DefaultColWidth := ColW;
    if FLibraryGrid.RowCount <> NewRows then FLibraryGrid.RowCount := NewRows;
    UpdateLibraryScroll(nil);
  end;
end;

procedure TFrmIPTV.UpdateLibraryScroll(Sender: TObject);
begin
  if not Assigned(FLibraryScroll) or not FLibraryGrid.Visible then Exit;
  if (GetWindowLong(FLibraryGrid.Handle, GWL_STYLE) and (WS_VSCROLL or WS_HSCROLL)) <> 0 then ShowScrollBar(FLibraryGrid.Handle, SB_BOTH, False);
  var Rows := Max(1, FLibraryGrid.ClientHeight div Max(1, FLibraryGrid.DefaultRowHeight));
  var BarWidth := MulDiv(16, CurrentPPI, 96);
  var ShowBar := FLibraryGrid.RowCount > Rows;
  var BaseMargin := MulDiv(8, CurrentPPI, 96);
  if ShowBar then
  begin
    if PlayerIsArabic then
    begin
      if FLibraryGrid.Margins.Left <> BaseMargin + BarWidth then FLibraryGrid.Margins.Left := BaseMargin + BarWidth;
    end
    else
    begin
      if FLibraryGrid.Margins.Right <> BaseMargin + BarWidth then FLibraryGrid.Margins.Right := BaseMargin + BarWidth;
    end;
  end
  else
  begin
    if FLibraryGrid.Margins.Left <> BaseMargin then FLibraryGrid.Margins.Left := BaseMargin;
    if FLibraryGrid.Margins.Right <> BaseMargin then FLibraryGrid.Margins.Right := BaseMargin;
  end;
  var BarX := FLibraryGrid.BoundsRect.Right;
  if PlayerIsArabic then BarX := FLibraryGrid.BoundsRect.Left - BarWidth;
  if (FLibraryScroll.Left <> BarX) or (FLibraryScroll.Top <> FLibraryGrid.Top) or
     (FLibraryScroll.Width <> BarWidth) or (FLibraryScroll.Height <> FLibraryGrid.Height) then
    FLibraryScroll.SetBounds(BarX, FLibraryGrid.Top, BarWidth, FLibraryGrid.Height);
  FLibraryScroll.UpdateRows(FLibraryGrid.TopRow, Rows, FLibraryGrid.RowCount);
  if FLibraryScroll.Visible <> ShowBar then
  begin
    FLibraryScroll.Visible := ShowBar;
    if ShowBar then FLibraryScroll.BringToFront;
  end;
end;

procedure TFrmIPTV.ScrollLibrary(Sender: TObject);
begin
  FLastCatalogInteraction := GetTickCount64;
  FLibraryGrid.TopRow := FLibraryScroll.FTopRow;
end;

procedure TFrmIPTV.SelectLibraryCell(Sender: TObject; ACol, ARow: Longint; var CanSelect: Boolean);
begin
  if PlayerIsArabic then ACol := FLibraryGrid.ColCount - ACol - 1;
  var Index := ARow * FLibraryGrid.ColCount + ACol;
  CanSelect := Index < FFilteredChannels.Count;
  if CanSelect then
  begin
    lstChannels.ItemIndex := Index;
    UpdateChannelInfoPanel;
  end;
end;

procedure TFrmIPTV.DrawLibraryCell(Sender: TObject; ACol, ARow: Longint;
  Cell: TRect; State: TGridDrawState);
begin
  var Surface := FLibraryGrid.Canvas;
  Surface.Brush.Style := bsSolid;
  Surface.Brush.Color := DP_COLOR_SURFACE;
  Surface.FillRect(Cell);
  if PlayerIsArabic then ACol := FLibraryGrid.ColCount - ACol - 1;
  var Index := ARow * FLibraryGrid.ColCount + ACol;
  if Index >= FFilteredChannels.Count then Exit;
  var Channel := FFilteredChannels[Index];
  var Pad := MulDiv(7, CurrentPPI, 96);
  InflateRect(Cell, -Pad, -Pad);
  var IsPoster := ClassifyMediaKind(Channel) <> 'Live TV';
  var Selected := Index = lstChannels.ItemIndex;
  Surface.Font.Name := PlayerUIFont;
  Surface.Font.Size := 9;
  Surface.Font.Style := [];
  var TitleHeight := Surface.TextHeight('Mg');
  var FooterHeight := Max(MulDiv(46, CurrentPPI, 96), TitleHeight * 2 + Pad * 2 + 2);
  var ArtPad := Pad;
  if IsPoster then ArtPad := MulDiv(3, CurrentPPI, 96);
  var Art := Rect(Cell.Left + ArtPad, Cell.Top + ArtPad, Cell.Right - ArtPad,
    Cell.Bottom - FooterHeight);
  if (Art.Width < 2) or (Art.Height < 2) then Exit;
  var Logo: TGPImage := nil;
  if Assigned(FLogoCache) then FLogoCache.TryGetValue(Channel.LogoUrl, Logo);
  var HasLogo := Assigned(Logo) and (Logo.GetWidth > 0) and (Logo.GetHeight > 0);
  var CardColor := DP_COLOR_ELEVATED;
  if Selected then CardColor := SelectedFill;
  var Graphic := TGPGraphics.Create(Surface.Handle);
  var Path := TGPGraphicsPath.Create;
  var Fill := TGPSolidBrush.Create(MakeGDIColor(CardColor));
  var Outline := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), CurrentPPI / 96);
  try
    Graphic.SetSmoothingMode(SmoothingModeAntiAlias); Graphic.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    for var Layer := 0 to 1 do
    begin
      var Bounds := Cell;
      var Diameter: Single := 24 * CurrentPPI / 96;
      if Layer = 1 then
      begin
        Bounds := Art;
        Diameter := 14 * CurrentPPI / 96;
        Fill.SetColor(MakeGDIColor(DP_COLOR_BG));
      end;
      Diameter := Min(Diameter, Min(Bounds.Width, Bounds.Height) - 1);
      var L: Single := Bounds.Left + 0.5;
      var T: Single := Bounds.Top + 0.5;
      var R: Single := Bounds.Right - 0.5;
      var B: Single := Bounds.Bottom - 0.5;
      Path.Reset;
      Path.AddArc(L, T, Diameter, Diameter, 180, 90);
      Path.AddArc(R - Diameter, T, Diameter, Diameter, 270, 90);
      Path.AddArc(R - Diameter, B - Diameter, Diameter, Diameter, 0, 90);
      Path.AddArc(L, B - Diameter, Diameter, Diameter, 90, 90);
      Path.CloseFigure;
      Graphic.FillPath(Fill, Path);
      if Layer = 0 then Graphic.DrawPath(Outline, Path);
    end;
    if HasLogo then
    begin
      var WidthRatio := Art.Width / Logo.GetWidth;
      var HeightRatio := Art.Height / Logo.GetHeight;
      Graphic.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      Graphic.SetPixelOffsetMode(PixelOffsetModeHighQuality);
      if IsPoster and (Logo.GetHeight > Logo.GetWidth) then
      begin
        var Cover := Max(WidthRatio, HeightRatio);
        var Texture := TGPTextureBrush.Create(Logo, WrapModeTileFlipXY);
        try
          Texture.ScaleTransform(Cover, Cover);
          Texture.TranslateTransform(Art.Left + (Art.Width - Logo.GetWidth * Cover) / 2,
            Art.Top + (Art.Height - Logo.GetHeight * Cover) / 2, MatrixOrderAppend);
          Graphic.FillPath(Texture, Path);
        finally
          Texture.Free;
        end;
      end
      else
      begin
        var StartColor := RGB(29, 44, 58);
        var EndColor := RGB(19, 25, 36);
        if PlayerLightTheme then
        begin
          StartColor := RGB(221, 234, 245);
          EndColor := RGB(244, 247, 251);
        end;
        var Tint := TGPLinearGradientBrush.Create(
          MakePoint(Art.Left, Art.Top), MakePoint(Art.Right, Art.Bottom),
          MakeGDIColor(StartColor), MakeGDIColor(EndColor));
        try Graphic.FillPath(Tint, Path); finally Tint.Free; end;
        var Inset := MulDiv(5, CurrentPPI, 96);
        var Fit := Min(Max(1, Art.Width - 2 * Inset) / Logo.GetWidth,
          Max(1, Art.Height - 2 * Inset) / Logo.GetHeight);
        var W: Single := Logo.GetWidth * Fit;
        var H: Single := Logo.GetHeight * Fit;
        Graphic.DrawImage(Logo, Art.Left + (Art.Width - W) / 2,
          Art.Top + (Art.Height - H) / 2, W, H);
      end;
    end;
    if Selected then
    begin
      var MarkerWidth := MulDiv(20, CurrentPPI, 96);
      var MarkerHeight := MulDiv(3, CurrentPPI, 96);
      var MarkerX := Cell.Left + (Cell.Width - MarkerWidth) div 2;
      var MarkerY := Cell.Bottom - MulDiv(6, CurrentPPI, 96);
      FillRoundedIPTV(Graphic, Rect(MarkerX, MarkerY, MarkerX + MarkerWidth,
        MarkerY + MarkerHeight), MarkerHeight, DP_COLOR_MUTED);
    end;
  finally
    Outline.Free;
    Fill.Free;
    Path.Free;
    Graphic.Free;
  end;
  if not HasLogo then
  begin
    EnsureChannelLogoAsync(Channel.LogoUrl);
    Surface.Brush.Style := bsClear;
    Surface.Font.Name := PlayerUIFont;
    Surface.Font.Size := 10;
    Surface.Font.Color := DP_COLOR_MUTED;
    var Pending := (Channel.LogoUrl <> '') and
      ((FLogoCache = nil) or not FLogoCache.ContainsKey(Channel.LogoUrl));
    if Pending then
    begin
      FArtworkTimer.Enabled := True;
      var G := TGPGraphics.Create(Surface.Handle);
      var Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_ACCENT), 2 * CurrentPPI / 96);
      try
        G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
        Pen.SetStartCap(LineCapRound);
        Pen.SetEndCap(LineCapRound);
        var D := MulDiv(20, CurrentPPI, 96);
        G.DrawArc(Pen, Single(Art.Left + (Art.Width - D) div 2),
          Single(Art.Top + (Art.Height - D) div 2), Single(D), Single(D),
          Single((GetTickCount64 div 3) mod 360), 245.0);
      finally
        Pen.Free;
        G.Free;
      end;
    end
    else
    begin
      var Kind := Translate(ClassifyMediaKind(Channel));
      DrawText(Surface.Handle, PChar(Kind), Length(Kind), Art,
        DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
    end;
  end;
  Surface.Brush.Style := bsClear;
  Surface.Font.Name := PlayerUIFont;
  Surface.Font.Size := 9;
  if Selected then Surface.Font.Style := [fsBold]
  else Surface.Font.Style := [];
  Surface.Font.Color := DP_COLOR_TEXT;
  var TextRect := Rect(Cell.Left + Pad, Art.Bottom + Pad, Cell.Right - Pad, Cell.Bottom - Pad);
  var Flags := DT_WORDBREAK or DT_END_ELLIPSIS or DT_NOPREFIX or DT_EDITCONTROL;
  if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
  if IsPoster then Flags := (Flags and not DT_RIGHT) or DT_CENTER;
  var Programme := HomeProgramme(Channel);
  if Programme = '' then
    DrawText(Surface.Handle, PChar(Channel.Name), Length(Channel.Name), TextRect, Flags)
  else
  begin
    Flags := (Flags and not (DT_WORDBREAK or DT_EDITCONTROL)) or DT_SINGLELINE;
    var ProgrammeRect := TextRect;
    TextRect.Bottom := TextRect.Top + TextRect.Height div 2;
    ProgrammeRect.Top := TextRect.Bottom;
    DrawText(Surface.Handle, PChar(Channel.Name), Length(Channel.Name), TextRect, Flags);
    Surface.Font.Size := 8;
    Surface.Font.Color := DP_COLOR_MUTED;
    DrawText(Surface.Handle, PChar(Programme), Length(Programme), ProgrammeRect, Flags);
  end;
  if IsPoster and (Channel.Rating > 0) then
  begin
    var RatingText := WideChar($2605) + ' ' + FormatFloat('0.0', Channel.Rating, TFormatSettings.Invariant);
    var BadgeW := MulDiv(48, CurrentPPI, 96);
    var BadgeH := MulDiv(20, CurrentPPI, 96);
    var BadgeX := Art.Left + Pad;
    if PlayerIsArabic then BadgeX := Art.Right - BadgeW - Pad;
    var BadgeR := Rect(BadgeX, Art.Top + Pad, BadgeX + BadgeW, Art.Top + Pad + BadgeH);
    var RatingGraphics := TGPGraphics.Create(Surface.Handle);
    try
      RatingGraphics.SetSmoothingMode(SmoothingModeAntiAlias); RatingGraphics.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      FillRoundedIPTV(RatingGraphics, BadgeR, BadgeH, RGB(28, 33, 32));
    finally
      RatingGraphics.Free;
    end;
    Surface.Font.Size := 8;
    Surface.Font.Style := [fsBold];
    Surface.Font.Color := RGB(104, 233, 157);
    DrawText(Surface.Handle, PChar(RatingText), Length(RatingText), BadgeR,
      DT_CENTER or DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX);
  end;

  var StarRect := LibraryStarRect(Cell);
  var CX: Single := (StarRect.Left + StarRect.Right) / 2;
  var CY: Single := (StarRect.Top + StarRect.Bottom) / 2;
  var Scale: Single := CurrentPPI / 96;
  var Heart := TGPGraphicsPath.Create;
  Heart.AddBezier(CX, CY - 3 * Scale, CX - 6 * Scale, CY - 10 * Scale,
    CX - 12 * Scale, CY - Scale, CX, CY + 7 * Scale);
  Heart.AddBezier(CX, CY + 7 * Scale, CX + 12 * Scale, CY - Scale,
    CX + 6 * Scale, CY - 10 * Scale, CX, CY - 3 * Scale);
  Heart.CloseFigure;

  Graphic := TGPGraphics.Create(Surface.Handle);
  try
    Graphic.SetSmoothingMode(SmoothingModeAntiAlias); Graphic.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    Fill := TGPSolidBrush.Create(MakeColor(145, 0, 0, 0));
    try
      if EqualRect(StarRect, FLibraryStarHover) then
        Graphic.FillEllipse(Fill, CX - 11 * Scale, CY - 11 * Scale, 22 * Scale, 22 * Scale);
      if Channel.IsFavorite then
        Fill.SetColor(MakeColor(255, 231, 49, 73))
      else
        Fill.SetColor(MakeColor(255, 218, 224, 233));
      Graphic.FillPath(Fill, Heart);
    finally
      Fill.Free;
    end;
  finally
    Graphic.Free;
    Heart.Free;
  end;
end;

procedure TFrmIPTV.LoadFavorites(FirstIndex: Integer);
var
  Ini: TAppSettings;
  FavList: TStringList;
  I, J: Integer;
begin
  Ini := TAppSettings.Create(GetIniPath);
  FavList := TStringList.Create;
  var FavSet := TDictionary<string, Boolean>.Create(TIStringComparer.Ordinal);
  try
    Ini.ReadSection('Favorites', FavList);
    for J := 0 to FavList.Count - 1 do
      FavSet.AddOrSetValue(FavList[J], True);
    var Scope := CurrentSourceKey;
    FIndexScope := Scope;
    var ConnLimit:=Ini.ReadInteger('CoreConnections',Scope,1);
    {$IFDEF QA_HOOK}
    ConnLimit:=StrToIntDef(GetEnvironmentVariable('VLC_QA_IPTV_CONNECTIONS'),ConnLimit);
    {$ENDIF}
    SetIPTVConnectionLimit(Scope,ConnLimit);
    {$IFDEF QA_HOOK}
    try TFile.AppendAllText(ExtractFilePath(ParamStr(0))+'qa_lease.txt',
      Format('set scope#=%d want=%d got=%d'#13#10,[Scope.GetHashCode,ConnLimit,IPTVConnectionLimit(Scope)])+QAIPTVLimitState(Scope)+#13#10);
    except end;
    {$ENDIF}
    SetIPTVDownloadBandwidth(StrToInt64Def(Ini.ReadString('CoreDownloads','KiBPerSecond','0'),0)*1024);
    if FCoreProfile='' then
      try FCoreProfile:=IPTVActiveProfile; except FCoreProfile:='default'; end;
    var Overrides := TStringList.Create;
    try
      Ini.ReadSectionValues('SourceFavoritesV1', Overrides);
      var Saved := TDictionary<string, Boolean>.Create;
      try
        for J := 0 to Overrides.Count - 1 do
          Saved.AddOrSetValue(Overrides.Names[J], Overrides.ValueFromIndex[J] = '1');
        var ChangedHistory := False;
        for I := FirstIndex to FChannels.Count - 1 do
        begin
          var Ch := FChannels[I];
          if Ch.ReadyKey<>'' then begin Ch.FavoriteKey := Ch.ReadyKey; Ch.ReadyKey := ''; end
          else Ch.FavoriteKey := ScopedItemKey(Scope,Ch.MediaKind,Ch.ProviderID,Ch.StreamUrl);
          Ch.HistoryKey := Ch.FavoriteKey;
          // Legacy Xtream playback paths contain an account-qualified media ID.
          if FXtreamTyped and not StartsStr('xtream-series:', Ch.StreamUrl) and
             (FRecentChannels.Count > 0) then
          begin
            var LegacyKey := THashSHA2.GetHashString(Ch.StreamUrl);
            var Rank := FRecentChannels.IndexOf(LegacyKey);
            if Rank >= 0 then
            begin
              for var Field in TArray<string>.Create('WatchPosition', 'WatchRemaining') do
              begin
                var Previous := Ini.ReadString(Field, LegacyKey, '');
                if (Previous <> '') and not Ini.ValueExists(Field, Ch.HistoryKey) then
                  Ini.WriteString(Field, Ch.HistoryKey, Previous);
              end;
              FRecentChannels[Rank] := Ch.HistoryKey;
              ChangedHistory := True;
            end;
          end;
          var Favorite: Boolean;
          if FCoreProfile<>'default' then Ch.IsFavorite:=False
          else if Saved.TryGetValue(Ch.FavoriteKey, Favorite) then Ch.IsFavorite := Favorite
          else if FXtreamTyped and FavSet.ContainsKey(Ch.StreamUrl) and
            not StartsText('xtream-series:', Ch.StreamUrl) then
            Ch.IsFavorite := True
          else Ch.IsFavorite := False;
        end;
        if ChangedHistory and (FCoreProfile='default') then Ini.WriteString('RecentChannels', 'Keys', FRecentChannels.CommaText);
        var Keys:TArray<string>; SetLength(Keys,FChannels.Count-FirstIndex);
        for I:=FirstIndex to FChannels.Count-1 do Keys[I-FirstIndex]:=FChannels[I].FavoriteKey;
        LoadIndexedFavorites(Keys);
        ScheduleIndexedRefresh;
      finally
        Saved.Free;
      end;
    finally
      Overrides.Free;
    end;
  finally
    FavSet.Free;
    FavList.Free;
    Ini.Free;
  end;
end;

procedure TFrmIPTV.SaveFavorites(Channel:TIPTVChannel);
begin
  RefreshChannelPolicy;
  if not ChannelPermitted(Channel) or (Channel.FavoriteKey='') then Exit;
  if FCoreProfile='' then FCoreProfile:=IPTVActiveProfile;
  Inc(FFavoritesEpoch); // a prior async read cannot overwrite the accepted click
  if not QueueIPTVFavorite(FCoreProfile,Channel.FavoriteKey,Channel.IsFavorite) then
  begin
    Channel.IsFavorite:=not Channel.IsFavorite;
    PlayerMessage(IPTVText('The favorite could not be queued for saving.','تعذر تجهيز حفظ المفضلة.'));
  end
  else begin Channel.LibraryEntry.Favorite:=Channel.IsFavorite; RefreshAfterStateWrite; end;
end;

// The item at the top of the grid/list before a rebuild of the same view.
// A page from the network can replace the cached item objects, so match by
// identity (provider ID, else stream URL and name); if the item is gone, keep
// the same position instead of jumping back to the top (owner: loading the
// next page threw the view back to the start while scrolling).
function TFrmIPTV.ScrollAnchorKey(Item: TIPTVChannel): string;
begin
  Result := '';
  if Item = nil then Exit;
  if Item.ProviderID <> '' then Result := 'p'#0 + Item.MediaKind + #0 + Item.ProviderID
  else Result := 'u'#0 + Item.StreamUrl + #0 + Item.Name;
end;

// Key is captured before the rebuild: the old object may be freed by then,
// so it is only compared by address, never read.
function TFrmIPTV.FindScrollAnchor(Anchor: TIPTVChannel; const Key: string; Fallback: Integer): Integer;
begin
  Result := -1;
  if (Anchor = nil) or (FFilteredChannels.Count = 0) then Exit;
  Result := FFilteredChannels.IndexOf(Anchor);
  if Result >= 0 then Exit;
  if Key <> '' then
    for var I := 0 to FFilteredChannels.Count - 1 do
      if ScrollAnchorKey(FFilteredChannels[I]) = Key then Exit(I);
  Result := EnsureRange(Fallback, 0, FFilteredChannels.Count - 1);
end;

function TFrmIPTV.SelectedChannel: TIPTVChannel;
begin
  Result := nil;
  if (lstChannels.ItemIndex >= 0) and (lstChannels.ItemIndex < FFilteredChannels.Count) then
    Result := FFilteredChannels[lstChannels.ItemIndex];
  if Result=FIndexedPlaceholder then Result:=nil;
  if Assigned(Result) then
  begin
    RefreshChannelPolicy;
    if not ChannelPermitted(Result) then Result := nil
    else if Result.Indexed and (Result.StreamUrl='') then HydrateIndexedSelection(Result);
  end;
end;

procedure TFrmIPTV.edtSearchChange(Sender: TObject);
begin
  FilterChannels;
  if Assigned(FStalkerSearchTimer) then
  begin
    FStalkerSearchTimer.Enabled := False;
    if (FStalkerPortal<>'') and (FSection in [2,3]) then FStalkerSearchTimer.Enabled := True;
  end;
end;

procedure TFrmIPTV.edtSearchKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    if (Sender = FOverlaySearch) and FSearchOverlay.Visible then ToggleSearchOverlay(nil)
    else edtSearch.Text := '';
    Key := 0;
  end
  else if (Key = VK_DOWN) and (lstChannels.Count > 0) then
  begin
    if Assigned(FStudioSurface) and FStudioSurface.CanFocus then
      FStudioSurface.SetFocus
    else if lstChannels.CanFocus then lstChannels.SetFocus;
    if lstChannels.ItemIndex < 0 then
      lstChannels.ItemIndex := 0;
    Key := 0;
  end;
end;

procedure TFrmIPTV.lstChannelsKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_RETURN:
    begin
      btnWatchClick(nil);
      Key := 0;
    end;
    VK_SPACE, Ord('F'):
    begin
      btnFavClick(nil);
      Key := 0;
    end;
    Ord('H'), Ord('C'):
    begin
      btnCheckHealthClick(nil);
      Key := 0;
    end;
  end;
end;

procedure TFrmIPTV.lstCategoriesClick(Sender: TObject);
var
  CatID: NativeInt;
  NextSection: Integer;
begin
  if lstCategories.ItemIndex >= 0 then
  begin
    CatID := NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
    NextSection := FSection;
    case CatID of
      1: NextSection := 4; // Favorites
      2: NextSection := 0; // Home / All Channels
      3: NextSection := 1; // Live TV
      4: NextSection := 2; // Movies / VOD
      5: NextSection := 3; // Series
    else
      if NextSection = 4 then NextSection := 0;
    end;
    if (lstCategories.ItemIndex = FLastAppliedCatIndex) and (NextSection = FLastAppliedSection) then
    begin
      RequestSelectedStalkerPage(False);
      Exit;
    end;
    FSection := NextSection;
    FCategoriesCollapsed := not (FSection in [1, 2, 3]);
    FindCategory(nil);
    for var Index := 0 to High(FLibrarySections) do
      TModernVectorButton(FLibrarySections[Index]).IsActive := Index = FSection;
    if (FSection >= 0) and (FSection <= High(FLibrarySections)) then
      FChannelHeading.Caption := FLibrarySections[FSection].Caption;
  end;
  RequestSelectedStalkerPage(False);
  FilterChannels;
  LayoutStudio(nil);
end;

procedure TFrmIPTV.lstChannelsClick(Sender: TObject);
begin
  UpdateChannelInfoPanel;
  if Assigned(FStudioSurface) then FStudioSurface.SectionChanged;
end;

procedure TFrmIPTV.UpdateChannelInfoPanel;
var
  Ch: TIPTVChannel;
  FmtBadge, HealthStr: string;
begin
  Ch := SelectedChannel;
  if Ch = nil then
  begin
    lblInfoName.Caption := Translate('Select a Channel...');
    lblInfoEPG.Caption := Translate('EPG: No channel selected');
    lblInfoUrl.Caption := '';
    lblInfoBadge.Caption := '';
    btnFav.Caption := Translate('Add to Favorites');
    Exit;
  end;

  if FXtreamTyped and StartsStr('xtream/movie/',Ch.ProviderID) and
     (GetTickCount64>=Ch.XtreamInfoAfter) and (Ch.Synopsis='') then
  begin
    Ch.XtreamInfoAfter := GetTickCount64+30000;
    var Generation := FPreviewGeneration;
    var Alive: TFunc<Boolean> := FLogoWindowAlive;
    var ID := Ch.ProviderID;
    LoadXtreamItemInfo(FLastM3USource,ID,
      procedure(Synopsis,Programme:string; ProgrammeEnds:Int64)
      begin
        if not Alive() or (Generation<>FPreviewGeneration) then Exit;
        var Selected := SelectedChannel;
        if (Selected=nil) or (Selected.ProviderID<>ID) then Exit;
        if Synopsis<>'' then Selected.Synopsis := Synopsis;
        if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
        UpdateChannelInfoPanel;
      end);
  end;
  RequestIndexedGuide(Ch);
  RequestProviderGuide(Ch);
  RequestSelectedMetadata(Ch);

  lblInfoName.Caption := Ch.Name;
  if Ch.GroupedVariantCount>1 then lblInfoName.Caption:=lblInfoName.Caption+
    Format(IPTVText(' (%d verified streams)',' (%d مصادر موثقة)'),[Ch.GroupedVariantCount]);

  var UtcNow := TTimeZone.Local.ToUniversalTime(Now);
  var CurProg := Default(TEPGCurrentInfo);
  if Assigned(FGuide) and (Ch.TvgId<>'') then CurProg := FGuide.GetCurrentProgram(Ch.TvgId,UtcNow);
  if not CurProg.HasProgram and Assigned(FProviderGuide) then
  begin
    var Native := FProviderGuide.GetCurrentProgram(Ch.ProviderID,UtcNow);
    if Native.HasProgram or (CurProg.NextTitle='') then CurProg := Native;
  end;
  if CurProg.HasProgram then
  begin
    lblInfoEPG.Caption := Format(Translate('NOW: %s (%s - %s) [%d%%]'),[CurProg.CurrentTitle,
      FormatDateTime('hh:nn',CurProg.CurrentStartLocal),FormatDateTime('hh:nn',CurProg.CurrentEndLocal),CurProg.ProgressPercent]);
    if CurProg.NextTitle<>'' then lblInfoEPG.Caption := lblInfoEPG.Caption+'  |  '+
      Format(Translate('NEXT: %s (%s)'),[CurProg.NextTitle,FormatDateTime('hh:nn',CurProg.NextStartLocal)]);
  end
  else if CurProg.NextTitle<>'' then lblInfoEPG.Caption := Format(Translate('NEXT: %s (%s)'),
    [CurProg.NextTitle,FormatDateTime('hh:nn',CurProg.NextStartLocal)])
  else if Ch.Group<>'' then lblInfoEPG.Caption := Format(Translate('Category: %s | EPG ID: %s'),[Ch.Group,Ch.TvgId])
  else lblInfoEPG.Caption := Translate('No programme guide loaded');
  lblInfoUrl.Caption := Ch.Group;
  if Ch.Synopsis<>'' then lblInfoUrl.Caption := Ch.Synopsis;

  if ClassifyMediaKind(Ch) = 'Series' then
    FmtBadge := Translate('Series')
  else if Pos('.m3u8', LowerCase(Ch.StreamUrl)) > 0 then
    FmtBadge := Translate('[HLS Live Stream]')
  else if Pos('.ts', LowerCase(Ch.StreamUrl)) > 0 then
    FmtBadge := Translate('[MPEG-TS Live Stream]')
  else if Pos('.mp4', LowerCase(Ch.StreamUrl)) > 0 then
    FmtBadge := Translate('[VOD Movie MP4]')
  else
    FmtBadge := Translate(ClassifyMediaKind(Ch));

  case Ch.Health of
    chOnline:   HealthStr := Format(Translate('ONLINE (%dms)'), [Ch.HealthLatencyMs]);
    chOffline:  HealthStr := Translate('OFFLINE (Broken Stream)');
    chChecking: HealthStr := Translate('CHECKING...');
  else
    HealthStr := Translate('Stream Health: Untested');
  end;

  lblInfoBadge.Caption := Format('%s  |  %s', [HealthStr, FmtBadge]);

  if Ch.IsFavorite then
  begin
    btnFav.Caption := Translate('Remove Favorite');
    btnFav.UseGlyph(ugHeartSolid);
    btnFav.Hint := btnFav.Caption;
  end
  else
  begin
    btnFav.Caption := Translate('Add to Favorites');
    btnFav.UseGlyph(ugHeart);
    btnFav.Hint := btnFav.Caption;
  end;
end;

procedure TFrmIPTV.lstChannelsDblClick(Sender: TObject);
begin
  btnWatchClick(Sender);
end;

procedure TFrmIPTV.btnWatchClick(Sender: TObject);
begin
  PlayChannel(SelectedChannel);
end;

type
  // Seasons as chips and the episodes as small cards below them, in one
  // scrolling board. One press plays an episode.
  TSeriesBoard = class(TCustomControl)
  private
    FSeasonNames: TArray<string>;
    FEpisodeNames: TArray<string>;
    FSeason, FEpisode, FHot, FScroll, FGrab: Integer; // Hot: season I = -2-I
    FOnSeason, FOnPlay: TNotifyEvent;
    FComing: TIPTVStudioSurface; // the episodes are being asked for
    FBuffer: TBitmap;
    function S(Value: Integer): Integer;
    function Mirror(const R: TRect): TRect;
    function ChipWidth(Index: Integer): Integer;
    function SeasonRect(Index: Integer): TRect;
    function GridTop: Integer;
    function Columns: Integer;
    function EpisodeRect(Index: Integer): TRect;
    function ContentHeight: Integer;
    function ThumbRect: TRect;
    function SpotAt(X, Y: Integer): Integer;
    procedure ScrollTo(Value: Integer);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TSeriesBoard.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  FBuffer := TBitmap.Create;
  FHot := -1;
  FGrab := -1;
  TabStop := True;
end;

destructor TSeriesBoard.Destroy;
begin
  FBuffer.Free;
  inherited;
end;

function TSeriesBoard.S(Value: Integer): Integer;
begin
  Result := MulDiv(Value,CurrentPPI,96);
end;

function TSeriesBoard.Mirror(const R: TRect): TRect;
begin
  Result := R;
  if PlayerIsArabic then Result := Rect(ClientWidth-R.Right,R.Top,ClientWidth-R.Left,R.Bottom);
end;

function TSeriesBoard.ChipWidth(Index: Integer): Integer;
begin
  FBuffer.Canvas.Font.Name := PlayerUIFont;
  FBuffer.Canvas.Font.PixelsPerInch := CurrentPPI;
  FBuffer.Canvas.Font.Size := 9;
  FBuffer.Canvas.Font.Style := [fsBold];
  Result := EnsureRange(FBuffer.Canvas.TextWidth(FSeasonNames[Index])+S(28),S(44),Max(S(44),ClientWidth-S(14)));
end;

function TSeriesBoard.SeasonRect(Index: Integer): TRect;
begin
  var X := 0;
  var Y := 0;
  for var I := 0 to Index do
  begin
    var W := ChipWidth(I);
    if (X>0) and (X+W>ClientWidth-S(14)) then begin X := 0; Inc(Y,S(40)); end;
    if I=Index then Exit(Mirror(Bounds(X,Y-FScroll,W,S(32))));
    Inc(X,W+S(8));
  end;
  Result := TRect.Empty;
end;

function TSeriesBoard.GridTop: Integer;
begin
  Result := 0;
  if Length(FSeasonNames)>0 then
    Result := SeasonRect(High(FSeasonNames)).Bottom+FScroll+S(16);
end;

function TSeriesBoard.Columns: Integer;
begin
  Result := Max(1,(ClientWidth-S(14)+S(10)) div (S(168)+S(10)));
end;

function TSeriesBoard.EpisodeRect(Index: Integer): TRect;
begin
  var Cols := Columns;
  var W := (ClientWidth-S(14)-(Cols-1)*S(10)) div Cols;
  Result := Mirror(Bounds((Index mod Cols)*(W+S(10)),GridTop+(Index div Cols)*S(62)-FScroll,W,S(52)));
end;

function TSeriesBoard.ContentHeight: Integer;
begin
  Result := GridTop+((Length(FEpisodeNames)+Columns-1) div Columns)*S(62);
end;

function TSeriesBoard.ThumbRect: TRect;
begin
  Result := TRect.Empty;
  var Whole := ContentHeight;
  if (Whole<=ClientHeight) or (ClientHeight<S(30)) then Exit;
  var H := Max(S(28),MulDiv(ClientHeight,ClientHeight,Whole));
  Result := Mirror(Bounds(ClientWidth-S(7),MulDiv(ClientHeight-H,FScroll,Whole-ClientHeight),S(5),H));
end;

function TSeriesBoard.SpotAt(X, Y: Integer): Integer;
begin
  for var I := 0 to High(FSeasonNames) do if PtInRect(SeasonRect(I),Point(X,Y)) then Exit(-2-I);
  for var I := 0 to High(FEpisodeNames) do if PtInRect(EpisodeRect(I),Point(X,Y)) then Exit(I);
  Result := -1;
end;

procedure TSeriesBoard.ScrollTo(Value: Integer);
begin
  Value := EnsureRange(Value,0,Max(0,ContentHeight-ClientHeight));
  if Value=FScroll then Exit;
  FScroll := Value;
  Invalidate;
end;

procedure TSeriesBoard.Resize;
begin
  inherited;
  FScroll := EnsureRange(FScroll,0,Max(0,ContentHeight-ClientHeight));
  Invalidate;
end;

procedure TSeriesBoard.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TSeriesBoard.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin
  Msg.Result := DLGC_WANTARROWS;
end;

procedure TSeriesBoard.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  if FHot<>-1 then begin FHot := -1; Invalidate; end;
end;

procedure TSeriesBoard.Paint;

  procedure Words(const Value: string; R: TRect; Ink: TColor; Bold, Center: Boolean);
  begin
    var C := FBuffer.Canvas;
    C.Font.Name := PlayerUIFont;
    C.Font.PixelsPerInch := CurrentPPI;
    C.Font.Size := 9;
    if Bold then C.Font.Style := [fsBold] else C.Font.Style := [];
    C.Font.Color := Ink;
    C.Brush.Style := bsClear;
    var Flags: Cardinal := DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS;
    if Center then Flags := Flags or DT_CENTER else if PlayerIsArabic then Flags := Flags or DT_RIGHT;
    if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
    DrawText(C.Handle,PChar(Value),Length(Value),R,Flags);
  end;

begin
  FBuffer.SetSize(Max(1,ClientWidth),Max(1,ClientHeight));
  FBuffer.Canvas.Brush.Style := bsSolid;
  FBuffer.Canvas.Brush.Color := DP_COLOR_SURFACE;
  FBuffer.Canvas.FillRect(ClientRect);
  var G := TGPGraphics.Create(FBuffer.Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    for var I := 0 to High(FSeasonNames) do
    begin
      var R := SeasonRect(I);
      if (R.Bottom<0) or (R.Top>ClientHeight) then Continue;
      var Fill := DP_COLOR_ELEVATED;
      if I=FSeason then Fill := SelectedFill(Ord(FHot=-2-I))
      else if FHot=-2-I then Fill := ButtonFill(False,1,0);
      FillRoundedIPTV(G,R,S(20),Fill);
      G.Flush(FlushIntentionSync);
      Words(FSeasonNames[I],R,IfThen((I=FSeason) or (FHot=-2-I),DP_COLOR_TEXT,DP_COLOR_MUTED),I=FSeason,True);
    end;
    for var I := 0 to High(FEpisodeNames) do
    begin
      var R := EpisodeRect(I);
      if (R.Bottom<0) or (R.Top>ClientHeight) then Continue;
      var Fill := DP_COLOR_ELEVATED;
      if I=FEpisode then Fill := SelectedFill(Ord(FHot=I)) else if FHot=I then Fill := ButtonFill(False,1,0);
      FillRoundedIPTV(G,R,S(22),Fill);
      var Disc := Bounds(R.Left+S(11),R.Top+S(11),S(30),S(30));
      if PlayerIsArabic then Disc.SetLocation(R.Right-S(41),Disc.Top);
      var Lit := (FHot=I) or (I=FEpisode);
      FillRoundedIPTV(G,Disc,S(30),MixColor(Fill,DP_COLOR_TEXT,0.08));
      DrawUiGlyph(G,ugPlaySolid,Disc.CenterPoint.X+S(1),Disc.CenterPoint.Y,S(13),
        MakeGDIColor(IfThen(Lit,DP_COLOR_ACCENT,DP_COLOR_MUTED)));
      G.Flush(FlushIntentionSync);
      if PlayerIsArabic then Words(FEpisodeNames[I],Rect(R.Left+S(10),R.Top,Disc.Left-S(10),R.Bottom),DP_COLOR_TEXT,I=FEpisode,False)
      else Words(FEpisodeNames[I],Rect(Disc.Right+S(10),R.Top,R.Right-S(10),R.Bottom),DP_COLOR_TEXT,I=FEpisode,False);
    end;
    if FComing<>nil then
    begin
      for var I := 0 to 3 do FComing.Bone(G,Mirror(Bounds(I*S(92),0,S(84),S(32))),S(10),Self);
      var Cols := Columns;
      var W := (ClientWidth-S(14)-(Cols-1)*S(10)) div Cols;
      for var I := 0 to Cols*(ClientHeight div S(62)+1)-1 do
      begin
        var R := Mirror(Bounds((I mod Cols)*(W+S(10)),S(48)+(I div Cols)*S(62),W,S(52)));
        if R.Bottom>ClientHeight then Break;
        FillRoundedIPTV(G,R,S(22),DP_COLOR_ELEVATED);
        FComing.Bone(G,FComing.Side(R,S(11),S(11),S(30),S(30)),S(15),Self);
        FComing.Bone(G,FComing.Side(R,S(51),S(21),W*48 div 100,S(10)),S(5),Self);
      end;
    end
    else if Length(FEpisodeNames)=0 then
      Words(Translate('Nothing here'),Rect(0,GridTop,ClientWidth,GridTop+S(60)),DP_COLOR_MUTED,False,True);
    var Thumb := ThumbRect;
    if not Thumb.IsEmpty then FillRoundedIPTV(G,Thumb,S(5),MixColor(DP_COLOR_SURFACE,DP_COLOR_TEXT,IfThen(FGrab>=0,0.5,0.28)));
  finally G.Free; end;
  Canvas.Draw(0,0,FBuffer);
end;

procedure TSeriesBoard.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FGrab>=0 then
  begin
    ScrollTo(MulDiv(Y-FGrab,ContentHeight-ClientHeight,Max(1,ClientHeight-ThumbRect.Height)));
    Exit;
  end;
  var Spot := SpotAt(X,Y);
  if Spot<>FHot then begin FHot := Spot; Invalidate; end;
  Cursor := IfThen(Spot=-1,crDefault,crHandPoint);
end;

procedure TSeriesBoard.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button<>mbLeft then Exit;
  if CanFocus then SetFocus;
  var Thumb := ThumbRect;
  if not Thumb.IsEmpty then
  begin
    var Wide := Thumb;
    InflateRect(Wide,S(5),0);
    if PtInRect(Wide,Point(X,Y)) then begin FGrab := Y-Thumb.Top; Invalidate; Exit; end;
  end;
  var Spot := SpotAt(X,Y);
  if Spot<=-2 then
  begin
    if FSeason=-2-Spot then Exit;
    FSeason := -2-Spot;
    if Assigned(FOnSeason) then FOnSeason(Self);
  end
  else if Spot>=0 then
  begin
    FEpisode := Spot;
    Invalidate;
    if Assigned(FOnPlay) then FOnPlay(Self);
  end;
end;

procedure TSeriesBoard.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FGrab>=0 then begin FGrab := -1; Invalidate; end;
end;

procedure TSeriesBoard.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  var Near := IfThen(PlayerIsArabic,-1,1);
  var Next := FEpisode;
  case Key of
    VK_RIGHT: Inc(Next,Near);
    VK_LEFT: Dec(Next,Near);
    VK_DOWN: Inc(Next,Columns);
    VK_UP: Dec(Next,Columns);
    VK_HOME: Next := 0;
    VK_END: Next := High(FEpisodeNames);
    VK_RETURN: begin Key := 0; if Assigned(FOnPlay) then FOnPlay(Self); Exit; end;
  else Exit;
  end;
  Key := 0;
  if (Next<0) or (Next>High(FEpisodeNames)) then Exit;
  FEpisode := Next;
  var R := EpisodeRect(Next);
  if R.Top<0 then ScrollTo(FScroll+R.Top) else if R.Bottom>ClientHeight then ScrollTo(FScroll+R.Bottom-ClientHeight);
  Invalidate;
end;

function TSeriesBoard.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  ScrollTo(FScroll-MulDiv(WheelDelta,S(93),120));
  Result := True;
end;

type
  TSeriesEpisodePane = class(TModernCardPanel)
  private
    FSeasons: System.JSON.TJSONArray;
    FBoard: TSeriesBoard;
    FPlay: TPlayerTextButton;
    FOnPlay: TProc<Integer, Integer>;
    FPoster: TPaintBox;
    FPosterURL: string;
    FNames: TArray<string>;
    procedure PaintPoster(Sender: TObject);
    procedure BackToCatalog(Sender: TObject);
    procedure RefreshEpisodes(Sender: TObject);
    procedure PlaySelected(Sender: TObject);
  public
    destructor Destroy; override;
    constructor CreateForTitle(AOwner: TComponent; const Title: string;
      Seasons: System.JSON.TJSONArray; const PosterURL, Synopsis, Rating: string; const OnPlay: TProc<Integer, Integer>);
  end;

constructor TSeriesEpisodePane.CreateForTitle(AOwner: TComponent;
  const Title: string; Seasons: System.JSON.TJSONArray; const PosterURL, Synopsis, Rating: string; const OnPlay: TProc<Integer, Integer>);

  procedure Place(Control: TControl; X, Y, W, H: Integer);
  begin
    if PlayerIsArabic then X := ClientWidth - X - W;
    Control.SetBounds(X, Y, W, H);
  end;

begin
  inherited Create(AOwner);
  FSeasons := Seasons;
  FOnPlay := OnPlay;
  FPosterURL := PosterURL;
  Parent := TWinControl(AOwner);
  CardColor := DP_COLOR_SURFACE;
  BorderColor := DP_COLOR_SURFACE;
  CornerRadius := 12;
  Font.Name := PlayerUIFont;
  Font.Size := 10;
  if PlayerIsArabic then BiDiMode := bdRightToLeft;
  var Scale := CurrentPPI;
  var Bounds := TIPTVStudioSurface(AOwner).MainRect;
  SetBounds(Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height);
  var Gap := MulDiv(22, Scale, 96);

  // Everything stands from the reading edge: the poster first, then the words.
  FPoster := TPaintBox.Create(Self);
  FPoster.Parent := Self;
  FPoster.OnPaint := PaintPoster;
  var PosterW := MulDiv(124, Scale, 96);
  var PosterH := MulDiv(182, Scale, 96);
  var Near := PosterW + Gap;
  var Room := ClientWidth - Near;
  var Side: TAnchorKind := akLeft;
  if PlayerIsArabic then Side := akRight;
  Place(FPoster, 0, 0, PosterW, PosterH);
  FPoster.Anchors := [Side, akTop];

  var Back := TPlayerTextButton.Create(Self);
  Back.Parent := Self;
  Back.Caption := Translate('Back');
  Back.OnClick := BackToCatalog;
  var BackWidth := Max(MulDiv(76, Scale, 96), Back.NeededWidth);
  Place(Back, ClientWidth - BackWidth, 0, BackWidth, MulDiv(34, Scale, 96));
  Back.Anchors := [akTop];
  if PlayerIsArabic then Back.Anchors := Back.Anchors + [akLeft] else Back.Anchors := Back.Anchors + [akRight];

  var Heading := TLabel.Create(Self);
  Heading.Parent := Self;
  Heading.AutoSize := False;
  Heading.Caption := Title;
  Heading.WordWrap := False;
  Heading.EllipsisPosition := epEndEllipsis;
  Heading.Hint := Title;
  Heading.ShowHint := True;
  Heading.Font.Size := 17;
  Heading.Font.Style := [fsBold];
  Heading.Font.Color := DP_COLOR_TEXT;
  Heading.Anchors := [akLeft, akTop, akRight];
  Place(Heading, Near, 0, Room - BackWidth - Gap, MulDiv(34, Scale, 96));

  // The score only when there is one, then how much there is to watch.
  var Episodes := 0;
  for var Index := 0 to Seasons.Count - 1 do
  begin
    var Name := '';
    if Seasons.Items[Index] is System.JSON.TJSONObject then
      Name := Trim(ProviderJSONText(System.JSON.TJSONObject(Seasons.Items[Index]), 'name'));
    if Name = '' then Name := Format('%s %d', [Translate('Season'), Index + 1])
    else if StartsText('Season ', Name) and (StrToIntDef(Trim(Copy(Name, 8, MaxInt)), -1) >= 0) then
      Name := Translate('Season') + ' ' + Trim(Copy(Name, 8, MaxInt));
    FNames := FNames + [Name];
    var Numbers := Seasons.Items[Index].FindValue('series');
    if Numbers is System.JSON.TJSONArray then Inc(Episodes, System.JSON.TJSONArray(Numbers).Count);
  end;
  var Facts := Format('%s: %d   ·   %s: %d', [Translate('Seasons'), Seasons.Count, Translate('Episodes'), Episodes]);
  var FactsAt := Near;
  if Rating <> '' then
  begin
    var Score := TLabel.Create(Self);
    Score.Parent := Self;
    Score.Caption := #$2605 + ' ' + Rating;
    if PlayerLightTheme then Score.Font.Color := RGB(130, 88, 10)
    else Score.Font.Color := RGB(248, 201, 93);
    Score.Font.Style := [fsBold];
    Score.ParentBiDiMode := False;
    Score.BiDiMode := bdLeftToRight;
    var ScoreWidth := Score.Width;
    Place(Score, Near, MulDiv(40, Scale, 96), ScoreWidth, MulDiv(22, Scale, 96));
    Score.Anchors := [Side, akTop];
    Inc(FactsAt, ScoreWidth + MulDiv(14, Scale, 96));
  end;
  var Amount := TLabel.Create(Self);
  Amount.Parent := Self;
  Amount.AutoSize := False;
  Amount.Caption := Facts;
  if Seasons.Count = 0 then Amount.Caption := Translate('Loading...');
  Amount.Font.Color := DP_COLOR_MUTED;
  Place(Amount, FactsAt, MulDiv(40, Scale, 96), ClientWidth - FactsAt, MulDiv(22, Scale, 96));
  Amount.Anchors := [akLeft, akTop, akRight];

  var Description := TLabel.Create(Self);
  Description.Parent := Self;
  Description.AutoSize := False;
  Description.WordWrap := True;
  Description.Font.Color := MixColor(DP_COLOR_MUTED, DP_COLOR_TEXT, 0.35);
  if (Synopsis = '') and (Seasons.Count > 0) then Description.Caption := Translate('Description unavailable')
  else Description.Caption := Synopsis;
  Description.Hint := Synopsis;
  Description.ShowHint := Synopsis <> '';
  Description.Anchors := [akLeft, akTop, akRight];
  Description.Canvas.Font := Description.Font;
  Place(Description, Near, MulDiv(70, Scale, 96), Room, 3 * Description.Canvas.TextHeight('Ay') + 2);

  FPlay := TPlayerTextButton.Create(Self);
  FPlay.Parent := Self;
  FPlay.Caption := Translate('Play');
  FPlay.UseGlyph(ugPlay);
  FPlay.IsAccent := True;
  FPlay.OnClick := PlaySelected;
  var PlayWidth := Max(MulDiv(118, Scale, 96), FPlay.NeededWidth);
  Place(FPlay, Near, PosterH - MulDiv(38, Scale, 96), PlayWidth, MulDiv(38, Scale, 96));
  FPlay.Anchors := [Side, akTop];

  FBoard := TSeriesBoard.Create(Self);
  FBoard.Parent := Self;
  var Top := PosterH + Gap;
  FBoard.SetBounds(0, Top, ClientWidth, Max(MulDiv(60, Scale, 96), ClientHeight - Top));
  FBoard.Anchors := [akLeft, akTop, akRight, akBottom];
  FBoard.FSeasonNames := FNames;
  FBoard.FOnSeason := RefreshEpisodes;
  FBoard.FOnPlay := PlaySelected;
  if Seasons.Count = 0 then FBoard.FComing := TIPTVStudioSurface(AOwner);
  RefreshEpisodes(nil);
end;

// The title opens at once; its seasons follow when the source has answered.
procedure TIPTVStudioSurface.OpenComingSeries(const Title, PosterURL, Synopsis, Rating: string);
begin
  var CameFrom := FPageTool;
  if (FSeriesPane<>nil) and (FPageTool<0) then CameFrom := FBackTool;
  CloseSeriesPane;
  FBackTool := CameFrom;
  FSeriesPane := TSeriesEpisodePane.CreateForTitle(Self,Title,System.JSON.TJSONArray.Create,PosterURL,Synopsis,Rating,nil);
  FSeriesPane.BringToFront;
  PositionInputs;
  FHost.ScheduleArtwork;
end;

procedure TSeriesEpisodePane.PaintPoster(Sender: TObject);
begin
  var G := TGPGraphics.Create(FPoster.Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    var Host := TIPTVStudioSurface(Owner).FHost;
    var Image: TGPImage;
    var Ready := (Host.FLogoCache <> nil) and Host.FLogoCache.TryGetValue(FPosterURL, Image) and (Image <> nil);
    // Under a picture the plate keeps clear of its edge.
    var Plate := FPoster.ClientRect;
    if Ready then InflateRect(Plate, -1, -1);
    FillRoundedIPTV(G, Plate, MulDiv(10, CurrentPPI, 96), DP_COLOR_ELEVATED);
    if not Ready then Exit;
    var Ratio := Min(FPoster.Width / Image.GetWidth, FPoster.Height / Image.GetHeight);
    var W := Round(Image.GetWidth * Ratio);
    var H := Round(Image.GetHeight * Ratio);
    G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    var Art := Rect((FPoster.Width-W) div 2, (FPoster.Height-H) div 2,
      (FPoster.Width-W) div 2+W, (FPoster.Height-H) div 2+H);
    var Texture := TGPTextureBrush.Create(Image, WrapModeClamp);
    var Path := TGPGraphicsPath.Create;
    try
      Texture.ScaleTransform(W / Image.GetWidth, H / Image.GetHeight);
      Texture.TranslateTransform(Art.Left, Art.Top, MatrixOrderAppend);
      RoundedIPTVPath(Path, Art, MulDiv(10, CurrentPPI, 96));
      G.FillPath(Texture, Path);
    finally
      Path.Free;
      Texture.Free;
    end;
  finally
    G.Free;
  end;
end;
procedure TSeriesEpisodePane.RefreshEpisodes(Sender: TObject);
begin
  FBoard.FEpisodeNames := nil;
  FBoard.FEpisode := 0;
  FBoard.FHot := -1;
  if (FBoard.FSeason >= 0) and (FBoard.FSeason < FSeasons.Count) and
     (FSeasons.Items[FBoard.FSeason] is System.JSON.TJSONObject) then
  begin
    var Season := System.JSON.TJSONObject(FSeasons.Items[FBoard.FSeason]);
    var Data := Season.FindValue('series');
    if (Data is System.JSON.TJSONArray) and (ProviderJSONText(Season, 'cmd') <> '') then
      for var Episode in System.JSON.TJSONArray(Data) do
        FBoard.FEpisodeNames := FBoard.FEpisodeNames + [Translate('Episode') + ' ' + Episode.Value];
  end;
  FBoard.FScroll := 0;
  FBoard.Invalidate;
  FPlay.Enabled := Length(FBoard.FEpisodeNames) > 0;
end;

procedure TSeriesEpisodePane.PlaySelected(Sender: TObject);
begin
  if (FBoard.FEpisode >= 0) and (FBoard.FEpisode <= High(FBoard.FEpisodeNames)) and Assigned(FOnPlay) then
    FOnPlay(FBoard.FSeason, FBoard.FEpisode);
end;

procedure TSeriesEpisodePane.BackToCatalog(Sender: TObject);
begin
  Hide;
  var Surface := TIPTVStudioSurface(Owner);
  if FBoard.FComing <> nil then Inc(Surface.FHost.FStalkerDetailIntent); // the answer is not wanted any more
  Surface.Invalidate;
  // Back to the page it was opened from.
  var Tool := Surface.FBackTool;
  if Tool<0 then Exit;
  var Host := Surface.FHost;
  var Alive := Host.FLogoWindowAlive;
  TThread.ForceQueue(nil,TThreadProcedure(procedure begin if Alive() then Host.OpenPage(Tool); end));
end;

destructor TSeriesEpisodePane.Destroy;
begin
  FSeasons.Free;
  inherited;
end;
procedure TFrmIPTV.PlayStalkerTitle(Ch: TIPTVChannel);
begin
  RefreshChannelPolicy;
  if not ChannelPermitted(Ch) then Exit;
  var PolicyCategory := ChannelCategoryKey(Ch);
  var IsXtream := StartsText('xtream-series://', Ch.StreamUrl);
  if not Assigned(FrmMain) or (not IsXtream and
    ((FStalkerPortal = '') or (FStalkerMAC = ''))) then Exit;
  var Path := Copy(Ch.StreamUrl, Length('stalker-title://') + 1, MaxInt);
  var Slash := Pos('/', Path);
  if (Slash = 0) and not IsXtream then Exit;
  var PortalType := Copy(Path, 1, Slash - 1);
  var TitleID := TNetEncoding.URL.Decode(Copy(Path, Slash + 1, MaxInt));
  var Title := Ch.Name;
  var PosterURL := Ch.LogoUrl;
  var Synopsis := Ch.Synopsis;
  var Rating := '';
  if Ch.Rating > 0 then
    Rating := FormatFloat('0.0', Ch.Rating) + ' / 10' +
      IfThen(Ch.RatingSource <> '', '  ' + Ch.RatingSource, '');
  var TitleKey := Ch.StreamUrl; var ProviderSeriesKey:=Ch.SeriesKey;
  Inc(FStalkerDetailIntent);
  var Detail := FStalkerDetailIntent;
  var Generation := FPreviewGeneration;
  var WindowAlive: TFunc<Boolean> := FLogoWindowAlive;
  var ShowSeasons: TProc<string> :=
    procedure(Content: string)
    begin
      if not WindowAlive() then Exit;
      if (Generation <> FPreviewGeneration) or (Detail <> FStalkerDetailIntent) or not Visible then Exit;
      // Another section was opened meanwhile: nothing comes up over it.
      if not Assigned(FStudioSurface) or (FStudioSurface.FSeriesPane=nil) then Exit;
      RefreshChannelPolicy;
      if not FChannelPolicy.MayAccessCached(PolicyCategory) then Exit;
      var Root := System.JSON.TJSONObject.ParseJSONValue(Content);
      try
        if (Root = nil) or not (Root.FindValue('js.data') is System.JSON.TJSONArray) then
        begin
          FStudioSurface.CloseSeriesPane;
          PlayerMessage(Translate('The provider did not return playable episodes.'));
          Exit;
        end;
        var Seasons := System.JSON.TJSONArray(Root.FindValue('js.data'));
        IndexSeriesEpisodes(Content,Title,TitleKey,PolicyCategory,CurrentSourceKey,FStalkerPortal,FStalkerMAC,FStalkerSourceStamp,ProviderSeriesKey,IsXtream,PosterURL);
        if Seasons.Count = 0 then
        begin
          FStudioSurface.CloseSeriesPane;
          PlayerMessage(Translate('The provider did not return playable episodes.'));
          Exit;
        end;
        if not Assigned(FStudioSurface) then Exit;
        var CameFrom := FStudioSurface.FBackTool;
        FStudioSurface.CloseSeriesPane;
        FStudioSurface.FBackTool := CameFrom;
        if Synopsis = '' then
        begin
          Synopsis := ProviderJSONText(Root,'js.description');
          if Synopsis = '' then Synopsis := ProviderJSONText(Seasons.Items[0],'description');
        end;
        var Data := System.JSON.TJSONArray(Seasons.Clone);
        FStudioSurface.FSeriesPane := TSeriesEpisodePane.CreateForTitle(FStudioSurface, Title, Data, PosterURL, Synopsis, Rating,
          procedure(SeasonIndex, EpisodeIndex: Integer)
          begin
            if not WindowAlive() or (Generation <> FPreviewGeneration) or (Detail <> FStalkerDetailIntent) or not Assigned(FrmMain) then Exit;
            RefreshChannelPolicy;
            if not FChannelPolicy.MayAccessCached(PolicyCategory) then Exit;
            var Season := Data.Items[SeasonIndex];
            var Episodes := Season.FindValue('series') as System.JSON.TJSONArray;
            if Episodes = nil then Exit;
            var EpisodeNumbers: TArray<string>;
            SetLength(EpisodeNumbers,Episodes.Count);
            for var I := 0 to Episodes.Count-1 do
              EpisodeNumbers[I] := Episodes.Items[I].Value;
            // The same identity as IndexSeriesEpisodes gives it.
            var Seen := Default(TLibraryEntry);
            var SeenLink := '';
            var SeasonID := ProviderJSONText(Season,'id',IntToStr(SeasonIndex));
            var Number := EpisodeNumbers[EpisodeIndex];
            Seen.SourceKey := CurrentSourceKey; Seen.Kind := 'Episode'; Seen.CategoryKey := PolicyCategory;
            Seen.SeasonNumber := StrToIntDef(SeasonID,SeasonIndex+1);
            Seen.EpisodeNumber := StrToIntDef(Number,EpisodeIndex+1);
            Seen.Title := Copy(Title+' — S'+IntToStr(Seen.SeasonNumber)+' E'+Number,1,1024);
            Seen.Group := Copy(Title,1,512);
            Seen.Artwork := PosterURL;
            if PosterURL<>'' then Seen.ArtworkCandidates := [PosterURL];
            if IsXtream then
            begin
              var Streams := Season.FindValue('stream_urls') as System.JSON.TJSONArray;
              if not Assigned(Streams) or (EpisodeIndex >= Streams.Count) then Exit;
              var Options := TStringList.Create;
              try
                Options.Add(':network-caching=1500');
                var EpisodeIDs := Season.FindValue('episode_ids') as TJSONArray;
                if not Assigned(EpisodeIDs) or (EpisodeIndex>=EpisodeIDs.Count) then Exit;
                var EpisodeID := EpisodeIDs.Items[EpisodeIndex].Value;
                Seen.ItemKey := ScopedItemKey(CurrentSourceKey,'Episode','xtream/series/'+TitleKey+'/'+EpisodeID,'');
                Seen.ProviderID := 'xtream/episode/'+EpisodeID;
                SeenLink := Streams.Items[EpisodeIndex].Value;
                FrmMain.WatchPlaylistStream(Streams.Items[EpisodeIndex].Value,
                  Title + ' - ' + Translate('Episode') + ' ' + EpisodeNumbers[EpisodeIndex],
                  Options, ScopedItemKey(CurrentSourceKey,'Episode',
                    'xtream/series/'+TitleKey+'/'+EpisodeIDs.Items[EpisodeIndex].Value,''),CurrentSourceKey,PolicyCategory);
              finally
                Options.Free;
              end;
            end
            else
            begin
              Seen.ItemKey := THashSHA2.GetHashString(FStalkerSourceStamp+'/'+TitleKey+'/'+SeasonID+'/'+Number);
              Seen.ProviderID := 'stalker/episode/'+THashSHA2.GetHashString(TitleKey+#0+SeasonID+#0+Number);
              SeenLink := 'stalker-cmd://'+TNetEncoding.URL.Encode('episode:'+Number+':'+ProviderJSONText(Season,'cmd'));
              FrmMain.WatchStalkerSeason(FStalkerPortal,FStalkerMAC,
              ProviderJSONText(Season,'cmd'),Title,
              FStalkerSourceStamp + '/' + TitleKey + '/' +
                ProviderJSONText(Season,'id',IntToStr(SeasonIndex)),
              EpisodeNumbers,EpisodeIndex,CurrentSourceKey,PolicyCategory);
            end;
            RememberPlayed(Seen,SeenLink,nil);
            if not KeepOpenDuringPlayback then Close;
          end);
        FStudioSurface.FSeriesPane.BringToFront;
        FStudioSurface.PositionInputs;
        ScheduleArtwork;
      finally
        Root.Free;
      end;
    end;
  if Assigned(FStudioSurface) then FStudioSurface.OpenComingSeries(Title,PosterURL,Synopsis,Rating);
  if IsXtream then
    LoadXtreamSeasons(FLastM3USource,
      TNetEncoding.URL.Decode(Copy(TitleKey, Length('xtream-series://') + 1, MaxInt)), ShowSeasons)
  else
    LoadStalkerSeasons(FStalkerPortal, FStalkerMAC, PortalType, TitleID, ShowSeasons);
end;

function TFrmIPTV.LiveByLink(const Link: string): TIPTVChannel;
begin
  Result := nil;
  if Link<>'' then
    for var Item in FChannels do
      if (Item.StreamUrl=Link) and (ClassifyMediaKind(Item)='Live TV') then
      begin
        if ChannelPermitted(Item) then Result := Item;
        Exit;
      end;
end;

procedure TFrmIPTV.NoteLiveChannel(Ch: TIPTVChannel);
begin
  if ClassifyMediaKind(Ch)<>'Live TV' then Exit;
  if not FStepping then
  begin
    FStepLinks := nil;
    FStepIndex := -1;
    SetLength(FStepLinks,FFilteredChannels.Count);
    for var I := 0 to FFilteredChannels.Count-1 do
    begin
      var Item := FFilteredChannels[I];
      if (Item=nil) or (Item=FIndexedPlaceholder) then Continue;
      FStepLinks[I] := Item.StreamUrl;
      if Item=Ch then FStepIndex := I;
    end;
    if FStepIndex<0 then FStepLinks := nil;
  end;
  FrmMain.NoteLiveChannel;
end;

function TFrmIPTV.StepChannel(Delta: Integer): Boolean;
begin
  Result := False;
  var Count := Length(FStepLinks);
  if FClosingForm or (Count<2) then Exit;
  RefreshChannelPolicy;
  var At := FStepIndex;
  for var Tries := 1 to Min(Count-1,40) do
  begin
    At := (At+Delta+Count) mod Count;
    var Ch := LiveByLink(FStepLinks[At]);
    if Ch=nil then Continue;
    FStepIndex := At;
    if FStepTimer=nil then
    begin
      FStepTimer := TTimer.Create(Self);
      FStepTimer.OnTimer := PlayStep;
    end;
    FStepTimer.Enabled := False;
    FStepTimer.Interval := 450;
    FStepTimer.Enabled := True;
    FrmMain.ShowOSD(Ch.Name);
    Exit(True);
  end;
end;

procedure TFrmIPTV.PlayStep(Sender: TObject);
begin
  FStepTimer.Enabled := False;
  if FClosingForm or (FStepIndex<0) or (FStepIndex>High(FStepLinks)) or not FrmMain.OnLiveChannel then Exit;
  var Ch := LiveByLink(FStepLinks[FStepIndex]);
  if Ch=nil then Exit;
  FStepping := True;
  try PlayChannel(Ch); finally FStepping := False; end;
end;

procedure TFrmIPTV.PlayChannel(Ch: TIPTVChannel);
var
  Opts: TStringList;
begin
  RefreshChannelPolicy;
  if not ChannelPermitted(Ch) then Exit;
  if (Ch=nil) or (Ch=FIndexedPlaceholder) then Exit;
  if Ch.Indexed then
  begin
    if Ch.GroupedVariantCount>1 then FindIndexedRelated(Ch.LibraryEntry,False)
    else OpenLibraryEntry(Ch.LibraryEntry);
    Exit;
  end;
  if not StartsText('stalker-cached://', Ch.StreamUrl) then
  begin
    Inc(FMoviePlayIntent);
    FResolvingMovie := '';
  end;
  if StartsText('stalker-cached://', Ch.StreamUrl) then
  begin
    var Generation := FPreviewGeneration;
    var ID := Ch.ProviderID;
    if (FResolvingMovieGeneration = Generation) and (FResolvingMovie = ID) then Exit;
    var Origin := Copy(Ch.StreamUrl, Length('stalker-cached://') + 1, MaxInt).Split(['/']);
    if (Length(Origin) <> 4) or (FStalkerPortal = '') or (FStalkerMAC = '') then
    begin
      PlayerMessage('This movie needs a portal connection before it can play.');
      Exit;
    end;
    var MovieCategory := Ch.ProviderCategoryID;
    if MovieCategory = '' then
      FStalkerCatIDs.TryGetValue('Movies / VOD' + #9 + Ch.Group, MovieCategory);
    Inc(FMoviePlayIntent);
    var Intent := FMoviePlayIntent;
    FResolvingMovie := ID;
    FResolvingMovieGeneration := Generation;
    var Alive: TFunc<Boolean> := FLogoWindowAlive;
    lblChannelCount.Caption := Translate('Resolving stream...');
    lblChannelCount.Show;
    FResultBadge.Hide;
    LayoutResultCount;
    LoadStalkerPage(FStalkerPortal, FStalkerMAC, 'vod',
      TNetEncoding.URL.Decode(Origin[1]), Ch.Group, StrToIntDef(Origin[0], 1),
      function: Boolean
      begin
        Result := Alive() and (Generation = FPreviewGeneration) and (Intent = FMoviePlayIntent);
      end,
      procedure(Content: string; Success: Boolean; Rows, Total, RequestedPage: Integer)
      begin
        var Command := '';
        if Success then
        begin
          var Matches := TObjectList<TIPTVChannel>.Create(True);
          try
            try
              var Guide: string;
              ParseCatalog(Content, Matches, Guide);
              for var Movie in Matches do
                if (Movie.ProviderID = ID) and StartsText('stalker-cmd://', Movie.StreamUrl) then
                begin
                  Command := Movie.StreamUrl;
                  Break;
                end;
            except
              Command := '';
            end;
          finally
            Matches.Free;
          end;
        end;
        TThread.Queue(nil, TThreadProcedure(
          procedure
          begin
            if not Alive() or (Generation <> FPreviewGeneration) or
               (Intent <> FMoviePlayIntent) then Exit;
            FResolvingMovie := '';
            lblChannelCount.Hide;
            FResultBadge.Show;
            LayoutResultCount;
            var Movie: TIPTVChannel;
            if (Command <> '') and FStalkerTitleIDs.TryGetValue(ID, Movie) then
            begin
              Movie.StreamUrl := Command;
              PlayChannel(Movie);
            end
            else
              PlayerMessage('Could not retrieve the movie from the portal.');
          end));
      end, nil, ID, nil, MovieCategory);
    Exit;
  end;
  var ResumeKey := '';
  if ClassifyMediaKind(Ch) <> 'Live TV' then
  begin
    if Ch.HistoryKey = '' then Ch.HistoryKey := ScopedItemKey(CurrentSourceKey,Ch.MediaKind,Ch.ProviderID,Ch.StreamUrl);
    ResumeKey := Ch.HistoryKey;
  end;

  if StartsText('stalker-title://', Ch.StreamUrl) or StartsText('xtream-series://', Ch.StreamUrl) then
  begin
    PlayStalkerTitle(Ch);
    Exit;
  end;

  if StartsText('stalker-cmd://', Ch.StreamUrl) then
  begin
    if (FStalkerPortal = '') or (FStalkerMAC = '') then
    begin
      PlayerMessage('Reconnect to the portal before playing this channel.');
      Exit;
    end;
    if Assigned(FrmMain) then
    begin
      RememberChannel(Ch);
      FrmMain.WatchStalkerChannel(FStalkerPortal, FStalkerMAC,
        TNetEncoding.URL.Decode(Copy(Ch.StreamUrl, Length('stalker-cmd://') + 1, MaxInt)), Ch.Name, ResumeKey,
        FCatalogPreview and (ResumeKey = ''),CurrentSourceKey,ChannelCategoryKey(Ch));
      NoteLiveChannel(Ch);
    if Visible and not KeepOpenDuringPlayback then Close;
    end;
    Exit;
  end;

  if Assigned(FrmMain) then
  begin
    RememberChannel(Ch);
    Opts := TStringList.Create;
    try
      Opts.Add(':network-caching=1500');
      for var Option in Ch.PlaybackOptions do Opts.Add(Option);
      FrmMain.WatchPlaylistStream(Ch.StreamUrl, Ch.Name, Opts, ResumeKey,CurrentSourceKey,ChannelCategoryKey(Ch));
    finally
      Opts.Free;
    end;
    FrmMain.ShowOSD('IPTV Live: ' + Ch.Name);
    NoteLiveChannel(Ch);
    if Visible and not KeepOpenDuringPlayback then Close;
  end;
end;

procedure TFrmIPTV.btnRecordStreamClick(Sender: TObject);
var
  Ch: TIPTVChannel;
  Opts: TStringList;
  RecDir, RecFile: string;
begin
  Ch := SelectedChannel;
  if (Ch=nil) or FCatalogPreview or (ClassifyMediaKind(Ch)<>'Live TV') or
     not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Ch)) then Exit;
  if not IsHTTPReference(Ch.StreamUrl) then
  begin
    PlayerMessage(Translate('Play this channel first, then use Record in the player.'));
    Exit;
  end;

  if Assigned(FrmMain) then
  begin
    RecDir := PlayerDataPath('recordings');
    System.SysUtils.ForceDirectories(RecDir);
    RecFile := TPath.Combine(RecDir, Format('IPTV_%s_%s.ts', [
      TRegEx.Replace(Ch.Name, '[^\w\-]', '_'),
      FormatDateTime('yyyymmdd_hhnnss', Now)
    ]));

    Opts := TStringList.Create;
    try
      Opts.Add(':network-caching=3000');
      Opts.Add(':http-user-agent=IPTVSmartersPlayer');
      Opts.Add(Format(':sout=#duplicate{dst=display,dst=std{access=file,mux=ts,dst=''%s''}}', [RecFile]));
      for var Option in Ch.PlaybackOptions do Opts.Add(Option);
      FrmMain.WatchPlaylistStream(Ch.StreamUrl,Ch.Name,Opts,'',CurrentSourceKey,ChannelCategoryKey(Ch));
    finally
      Opts.Free;
    end;
    FrmMain.ShowOSD('Recording IPTV Live: ' + ExtractFileName(RecFile));
    Close;
  end;
end;

procedure TFrmIPTV.btnEPGClick(Sender: TObject);
var Ch: TIPTVChannel; Text: string; Dialog: TOpenDialog;
begin
  Ch := SelectedChannel;
  if Ch=nil then
  begin
    PlayerMessage(IPTVText('Select a channel to see its programme guide.',
      'اختر قناة لعرض دليل برامجها.'));
    Exit;
  end;
  if not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Ch)) then Exit;
  if (FStalkerPortal<>'') or FXtreamTyped then
  begin
    var EmptySince: UInt64;
    if FProviderGuideEmpty.TryGetValue(Ch.ProviderID,EmptySince) and
       (GetTickCount64-EmptySince<10*60*1000) and
       (Length(FProviderGuide.ChannelProgrammes(Ch.ProviderID))=0) then
    begin
      PlayerMessage(Ch.Name+sLineBreak+sLineBreak+IPTVText('The provider returned no programme guide for this channel.',
        'لم يُرجع المزود دليل برامج لهذه القناة.'));
      Exit;
    end;
    FRequestedGuideID := Ch.ProviderID; FRequestedGuideArchive := False;
    RequestProviderGuide(Ch,True);
    // Nothing was requested (radio, no provider id, unsupported entry): answer
    // now from what is cached instead of leaving the button silent.
    if FProviderGuidePending <> '' then
    begin
      // Answer within a bounded time: a slow or busy provider queue used to
      // leave the button without any response.
      if FGuideAnswerTimer = nil then
      begin
        FGuideAnswerTimer := TTimer.Create(Self);
        FGuideAnswerTimer.Interval := 25000;
        FGuideAnswerTimer.OnTimer := GuideAnswerTimeout;
      end;
      FGuideAnswerTimer.Enabled := False;
      FGuideAnswerTimer.Enabled := True;
    end
    else
    begin
      FRequestedGuideID := '';
      if Assigned(FProviderGuide) and (Length(FProviderGuide.ChannelProgrammes(Ch.ProviderID))>0) then
        ShowChannelGuide(True)
      else
        PlayerMessage(Ch.Name+sLineBreak+sLineBreak+IPTVText('The provider returned no programme guide for this channel.',
          'لم يُرجع المزود دليل برامج لهذه القناة.'));
    end;
    Exit;
  end;
  Text := FGuide.Describe(Ch.TvgId, TTimeZone.Local.ToUniversalTime(Now));
  if (Text='') and Assigned(FProviderGuide) then
    Text := FProviderGuide.Describe(Ch.ProviderID,TTimeZone.Local.ToUniversalTime(Now));
  if Text <> '' then
  begin
    ShowChannelGuide(False);
    Exit;
  end;
  if (FGuideURL <> '') and (FRequest = nil) then
  begin
    if IsHTTPReference(FGuideURL) then
    begin
      LoadGuideAsync(FGuideURL,True);
      Exit;
    end;
  end;
  Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Title := Translate('Import an XMLTV programme guide');
    Dialog.Filter := LocalizeFilter('XMLTV / gzip|*.xml;*.xmltv;*.gz|All files|*.*');
    if not ExecutePlayerFileDialog(Dialog) then Exit;
    LoadGuideAsync(Dialog.FileName,True);
  finally Dialog.Free; end;
end;

procedure TFrmIPTV.ProbeChannels(const Channels:TArray<TIPTVChannel>);
type TProbe=record
  Key,URL,Category:string; Options:TArray<string>; Health:TChannelHealth;
  Latency:Integer; Indexed:Boolean; Entry:TLibraryEntry;
end;
begin
  if FHealthBusy or FClosingForm then Exit;
  RefreshChannelPolicy;
  var Probes:TArray<TProbe>:=nil;
  for var Ch in Channels do
  begin
    if Length(Probes)>=64 then Break;
    if not ChannelPermitted(Ch) or (Ch.FavoriteKey='') or
       (not Ch.Indexed and not IsHTTPReference(Ch.StreamUrl)) then Continue;
    var P:=Default(TProbe); P.Key:=Ch.FavoriteKey; P.URL:=Ch.StreamUrl;
    P.Category:=ChannelCategoryKey(Ch); P.Options:=Copy(Ch.PlaybackOptions);
    P.Indexed:=Ch.Indexed; if P.Indexed then P.Entry:=Ch.LibraryEntry;
    P.Health:=chUnknown; Ch.Health:=chChecking; Probes:=Probes+[P];
  end;
  if Length(Probes)=0 then Exit;
  FHealthBusy:=True; lstChannels.Invalidate;
  var Scope:=CurrentSourceKey; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Generation:=FPreviewGeneration; var Profile:=IPTVActiveProfile;
  var PolicyRoot:=IPTVCacheDirectory('channel-policy');
  var Task:=ScheduleIPTVTask('catalog:'+UIntToStr(NativeUInt(Self))+':probe:'+TGUID.NewGuid.ToString,tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var HTTP:THTTPClient:=nil; var Policy:TChannelPolicy:=nil;
      var ReceiveGuard:THTTPReceiveAdapter:=nil;
      var Deadline:=GetTickCount64+30000; var Busy:=False;
      var Lease:IIPTVConnectionLease;
      try
        Lease:=TryAcquireIPTVConnection(Scope,'health:'+TGUID.NewGuid.ToString);
        Busy:=Lease=nil;
        if not Busy and not Cancel.Cancelled then
        begin
          HTTP:=THTTPClient.Create; Policy:=TChannelPolicy.Create(PolicyRoot,Scope);
          HTTP.HandleRedirects:=False; HTTP.ConnectionTimeout:=2500; HTTP.ResponseTimeout:=3000;
          ReceiveGuard:=THTTPReceiveAdapter.Create(
            procedure(const Sender:TObject; ContentLength,ReadCount:Int64;var Abort:Boolean)
            begin Abort:=Abort or Cancel.Cancelled or not Alive() or (GetTickCount64>=Deadline) or (ReadCount>65536); end);
          HTTP.OnReceiveData:=ReceiveGuard.Receive;
          for var I:=0 to High(Probes) do
          begin
            if Cancel.Cancelled or not Alive() or (GetTickCount64>=Deadline) then Break;
            if not Policy.MayAccess(Probes[I].Category) then Continue;
            if Probes[I].Indexed then
            begin
              var Current:TLibraryEntry; var Locator:TLibraryLocator;
              if not ReadVerifiedLibraryLocator(Probes[I].Entry,Current,Locator,
                function:Boolean begin Result:=Cancel.Cancelled; end) then Continue;
              Probes[I].URL:=Locator.URL; Probes[I].Options:=Copy(Locator.Options);
            end;
            if not IsHTTPReference(Probes[I].URL) then Continue;
            HTTP.UserAgent:=''; HTTP.CustomHeaders['Referer']:='';
            for var Option in Probes[I].Options do
              if not TRegEx.IsMatch(Option,'[\x00-\x1f\x7f]') then
                if StartsText(':http-user-agent=',Option) then HTTP.UserAgent:=Copy(Option,Length(':http-user-agent=')+1,MaxInt)
                else if StartsText(':http-referrer=',Option) then HTTP.CustomHeaders['Referer']:=Copy(Option,Length(':http-referrer=')+1,MaxInt);
            var Started:=GetTickCount64;
            try
              var Reply:=HTTP.Head(Probes[I].URL);
              if (Reply.StatusCode>=200) and (Reply.StatusCode<300) then
              begin Probes[I].Health:=chOnline; Probes[I].Latency:=Integer(GetTickCount64-Started); end
              else if (Reply.StatusCode=404) or (Reply.StatusCode=410) then Probes[I].Health:=chOffline;
            except Probes[I].Health:=chUnknown; end;
          end;
        end;
      except
        // A single failed provider/locator must still release the busy indicator.
      end;
      if HTTP<>nil then HTTP.OnReceiveData:=nil;
      HTTP.Free; ReceiveGuard.Free; Policy.Free; Lease:=nil;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or Cancel.Cancelled or (Generation<>FPreviewGeneration) or (Profile<>IPTVActiveProfile) then Exit;
        FHealthBusy:=False;
        var ByKey:=TDictionary<string,Integer>.Create;
        var Targets:=TList<TIPTVChannel>.Create;
        try
          for var I:=0 to High(Probes) do ByKey.AddOrSetValue(Probes[I].Key,I);
          Targets.AddRange(FChannels);
          if FFilteredChannels.Virtual then Targets.AddRange(FFilteredChannels.ToArray);
          if Assigned(FFlyoutChannels) and FFlyoutChannels.Virtual then Targets.AddRange(FFlyoutChannels.ToArray);
          for var Ch in Targets do
          begin
            var Index:Integer;
            if ByKey.TryGetValue(Ch.FavoriteKey,Index) and
              (Ch.Indexed or (Ch.StreamUrl=Probes[Index].URL)) and
              (not Ch.Indexed or LibraryEntryStillMatches(Probes[Index].Entry,Ch.LibraryEntry)) then
            begin
              Ch.Health:=Probes[Index].Health; Ch.HealthLatencyMs:=Probes[Index].Latency;
              Ch.HealthCheckedAt:=GetTickCount;
            end;
          end;
        finally Targets.Free; ByKey.Free; end;
        lstChannels.Invalidate; FLibraryGrid.Invalidate; UpdateChannelInfoPanel;
        if Assigned(FrmMain) then
          if Busy then FrmMain.ShowOSD(IPTVText('No free source connection for health checks.','لا يوجد اتصال متاح بالمصدر لفحص القنوات.'))
          else FrmMain.ShowOSD(Format(IPTVText('Health checks processed up to %d loaded items.','تمت معالجة فحص حتى %d عنصرًا محمّلًا.'),[Length(Probes)]));
      end));
    end);
  if Task=nil then
  begin FHealthBusy:=False; FCoreStatus:=IPTVText('Background queue is busy.','طابور المهام مشغول.'); end;
end;

procedure TFrmIPTV.CheckStreamHealth(Channel: TIPTVChannel);
begin
  ProbeChannels(TArray<TIPTVChannel>.Create(Channel));
end;

procedure TFrmIPTV.CheckAllStreamsHealth;
begin
  ProbeChannels(FFilteredChannels.ToArray);
end;

procedure TFrmIPTV.btnCheckHealthClick(Sender: TObject);
begin
  if (SelectedChannel <> nil) and not (GetKeyState(VK_SHIFT) < 0) then
    CheckStreamHealth(SelectedChannel)
  else
    CheckAllStreamsHealth;
end;

procedure TFrmIPTV.btnExportM3UClick(Sender: TObject);
  function Clean(const Value: string): string;
  begin
    Result := Trim(TRegEx.Replace(Value,'["\x00-\x1f\x7f]',' '));
  end;
begin
  if FFilteredChannels.Virtual then begin ExportIndexedM3U; Exit; end;
  RefreshChannelPolicy;
  var Lines := TStringList.Create;
  var Categories := TStringList.Create;
  var Scope := CurrentSourceKey; var Generation := FPreviewGeneration;
  var Exported := 0;
  try
    var Header := '#EXTM3U';
    if FGuideURL<>'' then Header := Header+' url-tvg="'+Clean(FGuideURL)+'"';
    Lines.Add(Header);
    for var Ch in FFilteredChannels do
    begin
      if not ChannelPermitted(Ch) or TRegEx.IsMatch(Ch.StreamUrl,'[\x00-\x1f\x7f]') then Continue;
      // Internal portal/title locators cannot be played by an exported M3U.
      if not IsHTTPReference(Ch.StreamUrl) and not FileExists(Ch.StreamUrl) and
        not TRegEx.IsMatch(Ch.StreamUrl,'^(?:rtsp|rtp|udp|rtmp|srt|mms|mmsh)://',[roIgnoreCase]) then Continue;
      var Line := Format('#EXTINF:-1 tvg-id="%s" tvg-name="%s" group-title="%s" tvg-logo="%s" media-kind="%s" provider-id="%s"',
        [Clean(Ch.TvgId),Clean(Ch.Name),Clean(Ch.Group),Clean(Ch.LogoUrl),Clean(Ch.MediaKind),Clean(Ch.ProviderID)]);
      if Ch.ProviderCategoryID<>'' then Line := Line+' provider-category="'+Clean(TNetEncoding.URL.Encode(Ch.ProviderCategoryID))+'"';
      if Ch.Capabilities.Radio then Line := Line+' radio="true"';
      if Ch.Capabilities.ChannelNumber>0 then Line := Line+' tvg-chno="'+IntToStr(Ch.Capabilities.ChannelNumber)+'"';
      if Ch.Capabilities.AddedUTC>0 then Line := Line+' added-utc="'+IntToStr(Ch.Capabilities.AddedUTC)+'"';
      if Ch.Capabilities.ArchiveDays>0 then Line := Line+' catchup-days="'+IntToStr(Ch.Capabilities.ArchiveDays)+'"';
      if Ch.Capabilities.CatchupMode<>'' then Line := Line+' catchup="'+Clean(Ch.Capabilities.CatchupMode)+'"';
      if Ch.Capabilities.CatchupTemplate<>'' then Line := Line+' catchup-source="'+Clean(Ch.Capabilities.CatchupTemplate)+'"';
      Lines.Add(Line+','+Clean(Ch.Name));
      for var Option in Ch.PlaybackOptions do
        if (StartsText(':http-user-agent=',Option) or StartsText(':http-referrer=',Option)) and
          not TRegEx.IsMatch(Option,'[\x00-\x1f\x7f]') then
          Lines.Add('#EXTVLCOPT:'+Copy(Option,2,MaxInt));
      Lines.Add(Ch.StreamUrl); Categories.Add(ChannelCategoryKey(Ch)); Inc(Exported);
    end;
    if Exported=0 then
    begin PlayerMessage(Translate('No portable stream URLs are available in this selection.')); Exit; end;
    if not ExecutePlayerFileDialog(SaveDialogExport) then Exit;
    // Revalidate after a modal file picker, where the parental session may expire.
    if (Scope<>CurrentSourceKey) or (Generation<>FPreviewGeneration) then Exit;
    RefreshChannelPolicy;
    for var Category in Categories do if not FChannelPolicy.MayAccessCached(Category) then
    begin PlayerMessage(Translate('The source was locked. Export again after unlocking it.')); Exit; end;
    Lines.SaveToFile(SaveDialogExport.FileName,TEncoding.UTF8);
    if Assigned(FrmMain) then FrmMain.ShowOSD(Format(Translate('Exported %d channels to M3U.'),[Exported]));
  finally Categories.Free; Lines.Free; end;
end;

procedure TFrmIPTV.btnFavClick(Sender: TObject);
var
  Ch: TIPTVChannel;
begin
  if FCatalogPreview then Exit;
  Ch := SelectedChannel;
  if (Ch=nil) or not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Ch)) then Exit;

  Ch.IsFavorite := not Ch.IsFavorite;
  SaveFavorites(Ch);
  // Filtering may evict/free the selected SQL page. Copy values before it.
  var FavoriteNow:=Ch.IsFavorite; var FavoriteName:=Ch.Name;
  RebuildCategories;
  lstChannels.Invalidate;
  FLibraryGrid.Invalidate;
  if (FSection = 4) or FHomeHistory then FilterChannels;
  UpdateChannelInfoPanel;
  if Assigned(FrmMain) then
  begin
    if FavoriteNow then
      FrmMain.ShowOSD('Added to Favorites: ' + FavoriteName)
    else
      FrmMain.ShowOSD('Removed from Favorites: ' + FavoriteName);
  end;
end;

procedure TFrmIPTV.btnCopyUrlClick(Sender: TObject);
var
  Ch: TIPTVChannel;
begin
  Ch := SelectedChannel;
  if (Ch=nil) or not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Ch)) then Exit;
  if not IsHTTPReference(Ch.StreamUrl) then
  begin PlayerMessage(Translate('This item uses a provider resolver and has no portable stream URL.')); Exit; end;
  Clipboard.AsText := Ch.StreamUrl;
  if Assigned(FrmMain) then FrmMain.ShowOSD('Stream URL copied to clipboard.');
end;

procedure TFrmIPTV.btnCloseClick(Sender: TObject);
begin
  // btnClose is the Cancel button, so Esc reaches here (CM_DIALOGKEY) before
  // any edit's own OnKeyDown runs. Esc inside a search box acts on that box
  // only: its handler runs, or the text is cleared; the window stays open.
  // Only the library search boxes: Esc in connection fields still cancels.
  if (GetKeyState(VK_ESCAPE) < 0) and (ActiveControl is TEdit) and
     ((ActiveControl = edtSearch) or (ActiveControl = FOverlaySearch) or
      (ActiveControl = FFlyoutSearch) or (ActiveControl = FCategorySearch) or
      (Assigned(FStudioSurface) and (ActiveControl = FStudioSurface.FCategoryEdit))) then
  begin
    var Edit := TEdit(ActiveControl);
    if Assigned(Edit.OnKeyDown) then
    begin
      var Key: Word := VK_ESCAPE;
      Edit.OnKeyDown(Edit, Key, []);
    end
    else if Edit.Text <> '' then Edit.Text := ''
    else if Assigned(FStudioSurface) and (Edit = FStudioSurface.FCategoryEdit) and
            FStudioSurface.CanFocus then FStudioSurface.SetFocus;
    Exit;
  end;
  // Esc closes an open category/channel flyout first.
  if Assigned(FChannelFlyout) and FChannelFlyout.Visible and (GetKeyState(VK_ESCAPE) < 0) then
  begin
    CloseChannelFlyout(nil);
    Exit;
  end;
  Close;
end;

procedure TFrmIPTV.btnAddM3UClick(Sender: TObject);
begin
  rbM3UUrl.Checked := True;
  rbConnTypeClick(nil);
  btnSwitchServerClick(nil);
end;

procedure TFrmIPTV.btnConnectXtreamClick(Sender: TObject);
begin
  rbXtream.Checked := True;
  rbConnTypeClick(nil);
  btnSwitchServerClick(nil);
end;

procedure TFrmIPTV.btnOpenLocalM3UClick(Sender: TObject);
begin
  if ExecutePlayerFileDialog(OpenDialogM3U) then
    ParseM3UFile(OpenDialogM3U.FileName);
end;

procedure TFrmIPTV.btnRefreshClick(Sender: TObject);
begin
  FIndexedAutoSyncScope:='';
  if FStalkerPortal <> '' then
  begin
    FForceCatalogReload := True;
    BeginStalker(FStalkerPortal, FStalkerMAC);
    Exit;
  end;
  if FLastM3USource <> '' then
  begin
    if StartsText('http://', FLastM3USource) or StartsText('https://', FLastM3USource) then
      DownloadAndParseM3U(FLastM3USource, True)
    else
      ParseM3UFile(FLastM3USource);
  end
  else
  begin
    FChannels.Clear;
    LoadDefaultStreams;
    LoadFavorites;
    RebuildCategories;
    FilterChannels;
  end;
end;

procedure TFrmIPTV.lstCategoriesDrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
var
  Canvas: TCanvas;
  Text, LabelText, CountText: string;
  TextR, PillR: TRect;
  IsSel, HasCount: Boolean;
  G: TGPGraphics;
  R: TRect;
  OpenPos, I, Pad, PillW, PillH: Integer;
begin
  var List := TIPTVListBox(Control);
  if (Index < 0) or (Index >= List.Items.Count) then Exit;
  Canvas := List.Canvas;
  IsSel := (odSelected in State) or (odFocused in State);

  Canvas.Brush.Color := DP_COLOR_BG;
  Canvas.FillRect(Rect);

  R := Rect;
  List.ReserveScrollGutter(R);
  InflateRect(R, -4, -2);

  Text := List.Items[Index];
  LabelText := Text;
  CountText := '';
  HasCount := False;
  if EndsText(')', Text) then
  begin
    OpenPos := LastDelimiter('(', Text);
    if (OpenPos > 2) and (Text[OpenPos - 1] = ' ') then
    begin
      var Candidate := Copy(Text, OpenPos + 1, Length(Text) - OpenPos - 1);
      if Candidate <> '' then
      begin
        HasCount:=IsCatalogCountSuffix(Candidate);
        if HasCount then
        begin
          LabelText := Copy(Text, 1, OpenPos - 2);
          CountText := Candidate;
        end;
      end;
    end;
  end;

  Pad := MulDiv(8, CurrentPPI, 96);
  PillR := System.Types.Rect(0, 0, 0, 0);
  if HasCount then
  begin
    Canvas.Font.Name := PlayerUIFont;
    Canvas.Font.Size := 8;
    Canvas.Font.Style := [fsBold];
    PillW := Max(MulDiv(28, CurrentPPI, 96), Canvas.TextWidth(CountText) + MulDiv(14, CurrentPPI, 96));
    PillH := MulDiv(20, CurrentPPI, 96);
    var PillTop := R.Top + (R.Height - PillH) div 2;
    if PlayerIsArabic then
      PillR := System.Types.Rect(R.Left + Pad, PillTop, R.Left + Pad + PillW, PillTop + PillH)
    else
      PillR := System.Types.Rect(R.Right - Pad - PillW, PillTop, R.Right - Pad, PillTop + PillH);
  end;

  G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    if IsSel or ((List = FVisibleCategories) and (Index = FCategoryHotIndex)) then
      FillRoundedIPTV(G, R, MulDiv(12, CurrentPPI, 96), IfThen(IsSel, SelectedFill, DP_COLOR_HOVER));
    if HasCount then
      FillRoundedIPTV(G, PillR, PillR.Height, DP_COLOR_ELEVATED);
  finally
    G.Free;
  end;

  Canvas.Brush.Style := bsClear;
  Canvas.Font.Name := PlayerUIFont;
  if HasCount then
  begin
    Canvas.Font.Size := 8;
    Canvas.Font.Style := [];
    Canvas.Font.Color := DP_COLOR_MUTED;
    DrawText(Canvas.Handle, PChar(CountText), Length(CountText), PillR,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
  end;

  Canvas.Font.Size := 9;
  if IsSel then
  begin
    Canvas.Font.Color := DP_COLOR_TEXT;
    Canvas.Font.Style := [fsBold];
  end
  else
  begin
    Canvas.Font.Color := DP_COLOR_TEXT;
    Canvas.Font.Style := [];
  end;

  TextR := R;
  Inc(TextR.Left, MulDiv(10, CurrentPPI, 96));
  Dec(TextR.Right, MulDiv(10, CurrentPPI, 96));
  if HasCount then
  begin
    if PlayerIsArabic then TextR.Left := PillR.Right + MulDiv(8, CurrentPPI, 96)
    else TextR.Right := PillR.Left - MulDiv(8, CurrentPPI, 96);
  end;
  var TextFlags := DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
  if PlayerIsArabic then TextFlags := TextFlags or DT_RIGHT or DT_RTLREADING;
  DrawText(Canvas.Handle, PChar(LabelText), Length(LabelText), TextR, TextFlags);
end;

procedure TFrmIPTV.ChannelMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
begin
  var Index := lstChannels.ItemAtPos(Point(X, Y), True);
  if Index = FChannelHotIndex then Exit;
  FChannelHotIndex := Index;
  lstChannels.Invalidate;
end;

procedure TFrmIPTV.ChannelMouseLeave(Sender: TObject);
begin
  if FChannelHotIndex < 0 then Exit;
  FChannelHotIndex := -1;
  lstChannels.Invalidate;
end;

procedure TFrmIPTV.lstChannelsDrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
begin
  if (Index < 0) or (Index >= FFilteredChannels.Count) then Exit;
  var Ch := FFilteredChannels[Index];
  var Canvas := lstChannels.Canvas;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(Rect);
  var R := Rect;
  lstChannels.ReserveScrollGutter(R);
  InflateRect(R, -5, -3);
  var RTL := PlayerIsArabic;
  var Selected := odSelected in State;
  var Scale := CurrentPPI;
  var Pad := MulDiv(10, Scale, 96);
  var LogoSize := MulDiv(26, Scale, 96);
  var Number := IntToStr(Index + 1);
  var Badge := Translate(ClassifyMediaKind(Ch));
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := 8;
  Canvas.Font.Style := [];
  var NumberW := Max(MulDiv(17, Scale, 96), Canvas.TextWidth(Number));
  var BadgeW := Canvas.TextWidth(Badge) + 2 * Pad;
  var BadgeH := MulDiv(23, Scale, 96);
  var NumberX := R.Left + Pad + MulDiv(7, Scale, 96);
  var LogoX := NumberX + NumberW + Pad;
  var NameX := LogoX + LogoSize + Pad;
  var BadgeX := R.Right - BadgeW - Pad;
  var BadgeY := R.Top + (R.Height - BadgeH) div 2;
  var NumR := System.Types.Rect(NumberX, R.Top, NumberX + NumberW, R.Bottom);
  var LogoR := System.Types.Rect(LogoX, R.Top + (R.Height - LogoSize) div 2,
    LogoX + LogoSize, R.Top + (R.Height + LogoSize) div 2);
  var BadgeR := System.Types.Rect(BadgeX, BadgeY, BadgeX + BadgeW, BadgeY + BadgeH);
  var TextR := System.Types.Rect(NameX, R.Top, BadgeX - Pad, R.Bottom);
  if RTL then
  begin
    NumR := System.Types.Rect(R.Left + R.Right - NumR.Right, NumR.Top,
      R.Left + R.Right - NumR.Left, NumR.Bottom);
    LogoR := System.Types.Rect(R.Left + R.Right - LogoR.Right, LogoR.Top,
      R.Left + R.Right - LogoR.Left, LogoR.Bottom);
    BadgeR := System.Types.Rect(R.Left + R.Right - BadgeR.Right, BadgeR.Top,
      R.Left + R.Right - BadgeR.Left, BadgeR.Bottom);
    TextR := System.Types.Rect(R.Left + R.Right - TextR.Right, TextR.Top,
      R.Left + R.Right - TextR.Left, TextR.Bottom);
  end;

  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    if Selected or (Index = FChannelHotIndex) then
      FillRoundedIPTV(G, R, MulDiv(13, Scale, 96), IfThen(Selected, SelectedFill, DP_COLOR_HOVER))
    else
      FillRoundedIPTV(G, R, MulDiv(13, Scale, 96), DP_COLOR_ELEVATED);
    if Selected then
    begin
      var MarkerW := MulDiv(3, Scale, 96);
      var X := R.Left + MulDiv(4, Scale, 96);
      if RTL then X := R.Right - MulDiv(4, Scale, 96) - MarkerW;
      var Margin := MulDiv(9, Scale, 96);
      FillRoundedIPTV(G, System.Types.Rect(X, R.Top + Margin, X + MarkerW,
        R.Bottom - Margin), MarkerW, DP_COLOR_ACCENT);
    end;
    FillRoundedIPTV(G, BadgeR, BadgeH, DP_COLOR_BG);
    FillRoundedIPTV(G, LogoR, MulDiv(9, Scale, 96), DP_COLOR_BG);
    var Logo: TGPImage := nil;
    if Assigned(FLogoCache) then FLogoCache.TryGetValue(Ch.LogoUrl, Logo);
    if Assigned(Logo) and (Logo.GetWidth > 0) and (Logo.GetHeight > 0) then
    begin
      var Ratio := Min((LogoR.Width - 4) / Logo.GetWidth, (LogoR.Height - 4) / Logo.GetHeight);
      var W: Single := Logo.GetWidth * Ratio;
      var H: Single := Logo.GetHeight * Ratio;
      G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      G.DrawImage(Logo, LogoR.Left + (LogoR.Width - W) / 2,
        LogoR.Top + (LogoR.Height - H) / 2, W, H);
    end
    else EnsureChannelLogoAsync(Ch.LogoUrl);

    if Ch.Health <> chUnknown then
    begin
      var Color := RGB(245, 158, 11);
      if Ch.Health = chOnline then Color := RGB(16, 185, 129)
      else if Ch.Health = chOffline then Color := RGB(239, 68, 68);
      var D := MulDiv(6, Scale, 96);
      var X := LogoR.Right - D;
      if RTL then X := LogoR.Left;
      var Brush := TGPSolidBrush.Create(MakeGDIColor(TColor(Color)));
      try
        G.FillEllipse(Brush, X, LogoR.Bottom - D, D, D);
      finally
        Brush.Free;
      end;
    end;
  finally
    G.Free;
  end;

  Canvas.Brush.Style := bsClear;
  Canvas.Font.Color := DP_COLOR_MUTED;
  var CenterFlags := DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX;
  DrawText(Canvas.Handle, PChar(Number), Length(Number), NumR, CenterFlags);
  DrawText(Canvas.Handle, PChar(Badge), Length(Badge), BadgeR, CenterFlags);
  if Ch.IsFavorite then
  begin
    var HeartWidth := MulDiv(19, Scale, 96);
    var HeartRect := System.Types.Rect(TextR.Right - HeartWidth, TextR.Top, TextR.Right, TextR.Bottom);
    if RTL then
    begin
      HeartRect.Left := TextR.Left;
      HeartRect.Right := TextR.Left + HeartWidth;
      Inc(TextR.Left, HeartWidth);
    end
    else Dec(TextR.Right, HeartWidth);
    Canvas.Font.Color := RGB(231, 49, 73);
    var Heart := WideChar($2665);
    DrawText(Canvas.Handle, @Heart, 1, HeartRect, CenterFlags);
  end;
  var NameFlags := DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
  if RTL then NameFlags := NameFlags or DT_RIGHT or DT_RTLREADING;
  Canvas.Font.Size := 10;
  Canvas.Font.Color := DP_COLOR_TEXT;
  if Selected then Canvas.Font.Style := [fsBold];
  var Programme := HomeProgramme(Ch);
  if Programme = '' then
    DrawText(Canvas.Handle, PChar(Ch.Name), Length(Ch.Name), TextR, NameFlags)
  else
  begin
    var ProgrammeRect := TextR;
    TextR.Bottom := TextR.Top + TextR.Height div 2 + 2;
    ProgrammeRect.Top := TextR.Bottom - 2;
    DrawText(Canvas.Handle, PChar(Ch.Name), Length(Ch.Name), TextR, NameFlags);
    Canvas.Font.Size := 8;
    Canvas.Font.Style := [];
    Canvas.Font.Color := DP_COLOR_MUTED;
    DrawText(Canvas.Handle, PChar(Programme), Length(Programme), ProgrammeRect, NameFlags);
  end;
  Canvas.Brush.Style := bsSolid;
end;

procedure TFrmIPTV.ArtworkTick(Sender: TObject);
begin
  FArtworkTimer.Enabled := False;
  if Assigned(FStudioSurface) and FStudioSurface.Visible then
    FStudioSurface.Invalidate;
  if FClosingForm or not Showing or not FLibraryGrid.Visible then Exit;
  if FLibraryScroll.FDragging then FArtworkTimer.Enabled := True
  else FLibraryGrid.Invalidate;
end;

const
  MaxArtworkBytes = 2 * 1024 * 1024;

type
  EArtworkSizeLimit = class(EStreamError);
  EArtworkDeadline = class(EStreamError);

  TArtworkDownload = class(TMemoryStream)
  private
    FAlive:TFunc<Boolean>;
    FDeadline:UInt64;
  public
    constructor Create(const Alive:TFunc<Boolean>;Deadline:UInt64); reintroduce;
    function Write(const Buffer; Count: Longint): Longint; override;
  end;

constructor TArtworkDownload.Create(const Alive:TFunc<Boolean>;Deadline:UInt64);
begin inherited Create; FAlive:=Alive; FDeadline:=Deadline; end;

function TArtworkDownload.Write(const Buffer; Count: Longint): Longint;
begin
  if Assigned(FAlive) and not FAlive() then raise EAbort.Create('Artwork cancelled');
  if GetTickCount64>=FDeadline then raise EArtworkDeadline.Create('Artwork deadline exceeded');
  if (Count<0) or (Position>MaxArtworkBytes-Int64(Count)) then
    raise EArtworkSizeLimit.Create('Artwork download exceeds the size limit.');
  Result := inherited Write(Buffer, Count);
end;

function DecodeArtwork(const Stream: IStream; Data: TMemoryStream;
  out Info: TArtworkDecodeInfo): TGPImage;
begin
  Result := DecodeArtworkBitmap(Stream,Data,Info);
end;

procedure TFrmIPTV.MaybeFillStalkerViewport;
var Key: string; State: TStalkerPageState; Page, Capacity, Cols, H: Integer;
begin
  if FClosingForm or not Showing or not Assigned(FStudioSurface) or
     not FStudioSurface.Visible or not (FSection in [2,3]) or
     (FStalkerPortal='') or (FStalkerMAC='') or (Trim(edtSearch.Text)<>'') or
     ((FQuality<>nil) and (FQuality.ItemIndex>0)) then Exit;
  if FStudioSurface.FNav.Active or FStudioSurface.FReflow.Active or
     ((FStudioSurface.FSeriesPane<>nil) and FStudioSurface.FSeriesPane.Visible) then Exit;
  Key := ActiveStalkerPageKey;
  if (Key='') or not FStalkerPageStates.TryGetValue(Key,State) or (State<>spsPartial) or
     not FStalkerNextPage.TryGetValue(Key,Page) or (Page<2) or (Page>3) or
     (FStudioSurface.FFirstItem<>0) then Exit;
  Cols := FStudioSurface.VisibleColumns;
  if FLibraryGrid.Visible then
  begin
    H := FStudioSurface.CardRect(0,Cols).Height+FStudioSurface.S(14);
    if FStudioSurface.RowFlowEnabled then
      H := FStudioSurface.RowFlowCardHeight+FStudioSurface.S(14);
  end
  else
  begin Cols := 1; H := FStudioSurface.S(43); end;
  Capacity := Max(1,(FStudioSurface.GridRect.Height+FStudioSurface.S(14)) div Max(1,H))*Cols;
  if FFilteredChannels.Count<Capacity then RequestSelectedStalkerPage(True);
end;

procedure TFrmIPTV.MeasureEvent(const EventName, Key: string; A,B,C: Integer;
  const Detail: string);
begin
  if not Assigned(FMeasureLog) then Exit;
  if FMeasureLog.Count>=20000 then begin FMeasureOverflow := True; Exit; end;
  var O := TJSONObject.Create;
  try
    O.AddPair('event',EventName);
    O.AddPair('tick',UIntToStr(GetTickCount64));
    O.AddPair('utc_ms',IntToStr(MilliSecondsBetween(TTimeZone.Local.ToUniversalTime(Now),EncodeDate(1970,1,1))));
    O.AddPair('epoch',TJSONNumber.Create(FPreviewGeneration));
    O.AddPair('source',THashSHA2.GetHashString(FMeasureSalt+#0+FStalkerSourceStamp));
    O.AddPair('query',THashSHA2.GetHashString(Key));
    O.AddPair('kind',Copy(Key,1,Max(0,Pos(#9,Key)-1)));
    O.AddPair('scope',IfThen((Key='vod'+#9) or (Key='series'+#9),'all','other'));
    O.AddPair('a',TJSONNumber.Create(A)); O.AddPair('b',TJSONNumber.Create(B));
    O.AddPair('c',TJSONNumber.Create(C)); O.AddPair('detail',Detail);
    FMeasureLog.Add(O.ToJSON);
  finally O.Free; end;
end;

procedure TFrmIPTV.MeasureView(const Key: string; Total, NextPage: Integer);
begin
  if not Assigned(FMeasureLog) then Exit;
  if FMeasureLog.Count>=20000 then begin FMeasureOverflow := True; Exit; end;
  var O := TJSONObject.Create;
  try
    O.AddPair('event','view'); O.AddPair('tick',UIntToStr(GetTickCount64));
    O.AddPair('utc_ms',IntToStr(MilliSecondsBetween(TTimeZone.Local.ToUniversalTime(Now),EncodeDate(1970,1,1))));
    O.AddPair('epoch',TJSONNumber.Create(FPreviewGeneration));
    O.AddPair('source',THashSHA2.GetHashString(FMeasureSalt+#0+FStalkerSourceStamp));
    O.AddPair('query',THashSHA2.GetHashString(Key));
    O.AddPair('kind',Copy(Key,1,Max(0,Pos(#9,Key)-1)));
    O.AddPair('scope',IfThen((Key='vod'+#9) or (Key='series'+#9),'all','other'));
    O.AddPair('total',TJSONNumber.Create(Total));
    O.AddPair('loaded',TJSONNumber.Create(FFilteredChannels.Count));
    O.AddPair('next_page',TJSONNumber.Create(NextPage));
    var Filtered := (Trim(edtSearch.Text)<>'') or ((FQuality<>nil) and (FQuality.ItemIndex>0)) or
      ((FSort<>nil) and (FSort.ItemIndex>0));
    O.AddPair('filtered',TJSONBool.Create(Filtered));
    var IDs := TJSONArray.Create;
    O.AddPair('ids',IDs);
    for var I := 0 to Min(199,FFilteredChannels.Count-1) do
      IDs.Add(THashSHA2.GetHashString(TNetEncoding.URL.Decode(FFilteredChannels[I].ProviderID)));
    FMeasureLog.Add(O.ToJSON);
  finally O.Free; end;
end;

procedure TFrmIPTV.MeasureArtwork(Channel: TIPTVChannel; const EventName: string);
begin
  if not Assigned(FMeasureLog) or not Assigned(Channel) then Exit;
  if Channel.ProviderID='' then Exit;
  var Query := ActiveStalkerPageKey;
  if Query='' then Query := 'itv'+#9;
  var Key := UIntToStr(FPreviewGeneration)+#9+Query+#9+Channel.ProviderID+#9+Channel.LogoUrl+#9+EventName;
  if FMeasureSeen.ContainsKey(Key) then Exit;
  if FMeasureSeen.Count>=20000 then begin FMeasureOverflow := True; Exit; end;
  FMeasureSeen.Add(Key,True);
  var IDHash := THashSHA2.GetHashString(TNetEncoding.URL.Decode(Channel.ProviderID));
  var ImageHash := THashSHA2.GetHashString(Channel.LogoUrl);
  MeasureEvent(EventName,Query,Ord(Channel.LogoUrl<>''),0,0,IDHash+':'+ImageHash);
end;

function TFrmIPTV.ArtworkMayRequest(const URL: string): Boolean;
var Failure: TStalkerPageBackoff;
begin
  Result := False;
  if FClosingForm or FArtworkSuspended or (URL='') then Exit;
  if Assigned(FLogoCache) and FLogoCache.ContainsKey(URL) then Exit;
  if Assigned(FLogoPending) and FLogoPending.ContainsKey(URL) then Exit;
  if Assigned(FArtworkFailures) and FArtworkFailures.TryGetValue(URL,Failure) and
     (GetTickCount64<Failure.RetryAt) then Exit;
  Result := True;
end;

function TFrmIPTV.ArtworkIsLoading(const URL: string): Boolean;
begin
  Result := (URL<>'') and ((Assigned(FLogoPending) and FLogoPending.ContainsKey(URL)) or
    ArtworkMayRequest(URL));
end;

procedure TFrmIPTV.ArtworkPulseTick(Sender: TObject);
begin
  // Nothing moves while the wave rests, and a computer that needs long for a
  // picture is asked for fewer of them: at most a quarter of its time.
  var Now := GetTickCount64;
  if (Now mod (ShimmerSweep+ShimmerRest)>ShimmerSweep+60) or (Now<FPulseAfter) then Exit;
  if FStudioSurface<>nil then FPulseAfter := Now+Min(400,Round(FStudioSurface.FLastPaintMs*3));
  if FClosingForm or not Showing or not Assigned(FStudioSurface) or not FStudioSurface.Visible or
     FStudioSurface.FNav.Active or FStudioSurface.FReflow.Active or
     ((FStudioSurface.FSeriesPane<>nil) and FStudioSurface.FSeriesPane.Visible) then
  begin
    // A page beside the rail moves its own skeletons.
    FArtworkPulseTimer.Enabled := (FBoneOwner<>nil) and (FBoneOwner<>FStudioSurface);
    if FArtworkPulseTimer.Enabled then FBoneOwner.Invalidate;
    FBoneOwner := nil;
    Exit;
  end;
  if FBoneOwner<>nil then
  begin
    FBoneOwner := nil;
    FStudioSurface.Invalidate; // drawn again, they say so again
    Exit;
  end;
  for var URL in FArtworkVisible.Keys do
    if ArtworkIsLoading(URL) then
    begin FStudioSurface.Invalidate; Exit; end;
  FArtworkPulseTimer.Enabled := False;
end;

procedure TFrmIPTV.ResetArtworkSource;
begin
  CancelIPTVTasks('catalog:'+UIntToStr(NativeUInt(Self))+':probe:');
  FHealthBusy:=False;
  CloseChannelFlyout(nil);
  ResetIndexedView;
  FIndexedAvailable:=False; FIndexedCategories:=nil; FIndexedScope:='';
  Inc(FArtworkEpoch);
  FArtworkSuspended := True;
  if Assigned(FArtworkResume) then FArtworkResume.Enabled := False;
  if Assigned(FArtworkPulseTimer) then FArtworkPulseTimer.Enabled := False;
  if Assigned(FLogoCache) then FLogoCache.Clear;
  if Assigned(FLogoPending) then FLogoPending.Clear;
  if Assigned(FArtworkFailures) then FArtworkFailures.Clear;
  if Assigned(FArtworkMiss) then FArtworkMiss.Clear;
  if Assigned(FArtworkVisible) then FArtworkVisible.Clear;
  if Assigned(FArtworkUse) then FArtworkUse.Clear;
  if Assigned(FArtworkRendered) then FArtworkRendered.Clear;
  FArtworkBytes := 0;
  if Assigned(FStudioSurface) then
  begin
    FStudioSurface.FPosterCache.Clear;
    FStudioSurface.ClearCardRasters;
  end;
  // Old workers still count toward the global per-form limit until their
  // completion callback releases the slot; their results cannot publish.
end;

procedure TFrmIPTV.CacheDecodedArtwork(const URL: string; var Image: TGPImage);
var Bytes, OldBytes: Int64; OldKey: string; OldTick, Stamp: UInt64; OldImage: TGPImage;
begin
  if Image=nil then Exit;
  var Budget:=IPTVDecodedArtworkBudget;
  var MaxEntries:=IPTVDecodedEntryLimit;
  if FLogoCache.ContainsKey(URL) then begin FreeAndNil(Image); Exit; end;
  Bytes := Int64(Image.GetWidth)*Image.GetHeight*4;
  if (Bytes<=0) or (Bytes>Budget) then begin FreeAndNil(Image); Exit; end;
  while (FLogoCache.Count>=MaxEntries) or (FArtworkBytes+Bytes>Budget) do
  begin
    OldKey := ''; OldTick := High(UInt64);
    for var Candidate in FLogoCache.Keys do
    begin
      if FArtworkVisible.ContainsKey(Candidate) then Continue;
      Stamp := 0; FArtworkUse.TryGetValue(Candidate,Stamp);
      if (OldKey='') or (Stamp<OldTick) then begin OldKey := Candidate; OldTick := Stamp; end;
    end;
    if OldKey='' then
      for var Candidate in FLogoCache.Keys do
      begin OldKey := Candidate; Break; end;
    if OldKey='' then Break;
    OldBytes := 0;
    if FLogoCache.TryGetValue(OldKey,OldImage) and Assigned(OldImage) then
      OldBytes := Int64(OldImage.GetWidth)*OldImage.GetHeight*4;
    FLogoCache.Remove(OldKey); FArtworkUse.Remove(OldKey);
    if Assigned(FStudioSurface) then
    begin
      FStudioSurface.FPosterCache.Remove(OldKey+'|poster-fit');
      FStudioSurface.FPosterCache.Remove(OldKey+'|live-fit');
      FStudioSurface.FPosterCache.Remove(OldKey+'|backdrop');
      FStudioSurface.FPosterCache.Remove(OldKey+'|live-cover');
    end;
    Dec(FArtworkBytes,OldBytes);
  end;
  if FArtworkBytes+Bytes>Budget then begin FreeAndNil(Image); Exit; end;
  FLogoCache.Add(URL,Image); Image := nil;
  Inc(FArtworkBytes,Bytes);
  FArtworkUse.AddOrSetValue(URL,GetTickCount64);
  if Assigned(FStudioSurface) then
  begin
    FStudioSurface.FPosterCache.Remove(URL+'|poster-fit');
    FStudioSurface.FPosterCache.Remove(URL+'|live-fit');
    FStudioSurface.FPosterCache.Remove(URL+'|backdrop');
    FStudioSurface.FPosterCache.Remove(URL+'|live-cover');
  end;
end;

procedure TFrmIPTV.ScheduleArtwork;
begin
  if FClosingForm then Exit;
  if FArtworkResume = nil then
  begin
    FArtworkResume := TTimer.Create(Self);
    FArtworkResume.Enabled := False;
    FArtworkResume.Interval := 75;
    FArtworkResume.OnTimer := ResumeArtwork;
  end;
  if FArtworkResume.Interval<>75 then FArtworkResume.Interval := 75;
  FArtworkResume.Enabled := True;
end;

procedure TFrmIPTV.SelectArtworkAlternative(Channel: TIPTVChannel);
var Failure: TStalkerPageBackoff; Tick: UInt64;
begin
  if not Assigned(Channel) or not Assigned(FArtworkFailures) or
     (Length(Channel.ArtworkCandidates)<2) or (Channel.LogoUrl='') then Exit;
  if Assigned(FLogoCache) and FLogoCache.ContainsKey(Channel.LogoUrl) then Exit;
  if Assigned(FLogoPending) and FLogoPending.ContainsKey(Channel.LogoUrl) then Exit;
  Tick := GetTickCount64;
  if not FArtworkFailures.TryGetValue(Channel.LogoUrl,Failure) or
     (Failure.Failures<3) or (Tick>=Failure.RetryAt) then Exit;
  for var Candidate in Channel.ArtworkCandidates do
  begin
    if Candidate=Channel.LogoUrl then Continue;
    if (Assigned(FLogoCache) and FLogoCache.ContainsKey(Candidate)) or
       not FArtworkFailures.TryGetValue(Candidate,Failure) or (Tick>=Failure.RetryAt) or
       (Failure.Failures<3) then
    begin
      MeasureEvent('art_alternate',ActiveStalkerPageKey,0,0,0,
        THashSHA2.GetHashString(TNetEncoding.URL.Decode(Channel.ProviderID))+':'+
        THashSHA2.GetHashString(Channel.LogoUrl)+':'+THashSHA2.GetHashString(Candidate));
      Channel.LogoUrl := Candidate;
      Exit;
    end;
  end;
end;

type
  // Shared by the page and its helpers; the last one to leave takes it away.
  TPrimeJob = class(TInterfacedObject, IInterface)
  public
    Guard: TCriticalSection;
    Done: TEvent;
    Files: TArray<string>;
    Images: TArray<TGPImage>;
    Missing: TArray<Boolean>;
    Next, Finished: Integer;
    Closed: Boolean;
    constructor Create(const AFiles: TArray<string>);
    destructor Destroy; override;
    procedure Work;
  end;

constructor TPrimeJob.Create(const AFiles: TArray<string>);
begin
  inherited Create;
  Guard := TCriticalSection.Create;
  Done := TEvent.Create(nil,True,False,'');
  Files := AFiles;
  SetLength(Images,Length(Files));
  SetLength(Missing,Length(Files));
end;

destructor TPrimeJob.Destroy;
begin
  for var Image in Images do Image.Free;
  Done.Free;
  Guard.Free;
  inherited;
end;

procedure TPrimeJob.Work;
begin
  while not Closed do
  begin
    var I := TInterlocked.Increment(Next)-1;
    if I>High(Files) then Exit;
    var Image: TGPImage := nil;
    var Absent := False;
    try
      Absent := not TFile.Exists(Files[I]) or (TFile.GetLastWriteTimeUtc(Files[I])<=TTimeZone.Local.ToUniversalTime(Now)-60);
      if not Absent then
      begin
        var Data := TFile.ReadAllBytes(Files[I]);
        if (Length(Data)>0) and (Length(Data)<=MaxArtworkBytes) then
        begin
          var Memory := TMemoryStream.Create;
          var Stream: IStream := TStreamAdapter.Create(Memory,soOwned);
          Memory.WriteBuffer(Data[0],Length(Data));
          Memory.Position := 0;
          var Info: TArtworkDecodeInfo;
          Image := DecodeArtwork(Stream,Memory,Info);
        end;
      end;
    except FreeAndNil(Image); end;
    Guard.Enter;
    try
      Images[I] := Image;
      Missing[I] := Absent;
      Inc(Finished);
      if Finished=Length(Files) then Done.SetEvent;
    finally Guard.Leave; end;
  end;
end;

// A page that opens takes its pictures from the disk before it is painted, so
// what was seen before does not appear one by one again. What is not here, or
// takes too long, comes the usual way.
procedure TFrmIPTV.PrimeArtwork(const Wanted: TArray<string>);
const Patience = 160;
begin
  if (Length(Wanted)=0) or FClosingForm or FArtworkSuspended or FLibraryScroll.FDragging then Exit;
  if FLogoCache=nil then FLogoCache := TObjectDictionary<string,TGPImage>.Create([doOwnsValues]);
  if FLogoPending=nil then FLogoPending := TDictionary<string,Boolean>.Create;
  if FArtworkMiss=nil then FArtworkMiss := TDictionary<string,Boolean>.Create;
  var URLs: TArray<string> := nil;
  var Here := 0;
  for var URL in Wanted do
    if FLogoCache.ContainsKey(URL) then Inc(Here)
    else if not FArtworkMiss.ContainsKey(URL) and ArtworkMayRequest(URL) and not StartsText('artwork-disk:',URL) then
      URLs := URLs+[URL];
  // A row that scrolls in is not worth a stop.
  if (URLs=nil) or (Length(URLs)<Here) then Exit;
  var Scope := FStalkerSourceStamp;
  if Scope='' then Scope := THashSHA2.GetHashString(FRequestURL);
  var Folder := '';
  if GetEnvironmentVariable('VLC_ARTWORK_QA')='1' then Folder := GetEnvironmentVariable('VLC_ARTWORK_QA_CACHE');
  if Folder='' then Folder := IPTVCacheDirectory('iptv-artwork-v4');
  var Files: TArray<string> := nil;
  for var URL in URLs do Files := Files+[TPath.Combine(Folder,THashSHA2.GetHashString(Scope+#0+URL)+'.img')];
  var Job := TPrimeJob.Create(Files);
  var Keep: IInterface := Job;
  for var I := 1 to Min(Length(Files),EnsureRange(TThread.ProcessorCount,1,4)) do
  begin
    var Hold := Keep;
    TThread.CreateAnonymousThread(procedure begin if Hold<>nil then Job.Work; end).Start;
  end;
  Job.Done.WaitFor(Patience);
  Job.Closed := True;
  Job.Guard.Enter;
  try
    for var I := 0 to High(URLs) do
      if Job.Images[I]<>nil then
      begin
        FArtworkVisible.AddOrSetValue(URLs[I],True); // not to be put out by the next one
        CacheDecodedArtwork(URLs[I],Job.Images[I]);
      end
      else if Job.Missing[I] then FArtworkMiss.AddOrSetValue(URLs[I],True);
  finally Job.Guard.Leave; end;
end;

procedure TFrmIPTV.PrimeSurface;
var Wanted: TArray<string>; Card, View: TRect; Offset: Integer;

  procedure Want(Channel: TIPTVChannel);
  begin
    if (Channel<>nil) and (Channel.LogoUrl<>'') and not MatchStr(Channel.LogoUrl,Wanted) then Wanted := Wanted+[Channel.LogoUrl];
  end;

begin
  Wanted := nil;
  if FSection=0 then
  begin
    Want(FFeaturedChannel);
    for var I := 0 to High(FStudioSurface.FShelf) do
      if (FStudioSurface.FShelf[I]<FChannels.Count) and not FStudioSurface.ShelfCard(I).IsEmpty then
        Want(FChannels[FStudioSurface.FShelf[I]]);
  end;
  var First := Max(0,FStudioSurface.FFirstItem);
  if FLibraryGrid.Visible then
    for var I := First to Min(FFilteredChannels.Count-1,First+79) do
    begin
      if not FStudioSurface.InspectArtworkCard(I,Card,View,Offset) then Break;
      if Card.Top>View.Bottom then Break;
      if (Card.Bottom>View.Top) then Want(FFilteredChannels[I]);
    end
  else if FSection<>0 then
    for var I := First to Min(FFilteredChannels.Count-1,First+79) do
    begin
      if FStudioSurface.ListRowRect(I).Top>FStudioSurface.GridRect.Bottom then Break;
      Want(FFilteredChannels[I]);
    end;
  PrimeArtwork(Wanted);
end;

procedure TFrmIPTV.ResumeArtwork(Sender: TObject);
var View, Card, Intersection: TRect; First, Last, Offset, Cols, H, LastVisible: Integer;
    URL: string; Failure: TStalkerPageBackoff; Due, Tick: UInt64;
    Wanted: TList<string>;
begin
  FArtworkResume.Enabled := False;
  if FClosingForm or not Showing then Exit;
  if not Assigned(FStudioSurface) or not FStudioSurface.Visible then
  begin FLibraryGrid.Invalidate; lstChannels.Invalidate; Exit; end;
  if (FStudioSurface.FSeriesPane is TSeriesEpisodePane) and FStudioSurface.FSeriesPane.Visible then
  begin
    EnsureChannelLogoAsync(TSeriesEpisodePane(FStudioSurface.FSeriesPane).FPosterURL);
    Exit;
  end;
  if FStudioSurface.FSeriesPane is TLibraryPane then
  begin
    FArtworkVisible.Clear;
    Wanted := TList<string>.Create;
    try
      TLibraryPane(FStudioSurface.FSeriesPane).VisibleArt(Wanted);
      for URL in Wanted do
      begin
        FArtworkVisible.AddOrSetValue(URL,True);
        if Assigned(FLogoCache) and FLogoCache.ContainsKey(URL) then FArtworkUse.AddOrSetValue(URL,GetTickCount64)
        else if ArtworkMayRequest(URL) and (FArtworkWorkers<IPTVArtworkWorkerLimit) then EnsureChannelLogoAsync(URL);
      end;
      // A picture that failed gets its next turn while the page is open.
      Tick := GetTickCount64; Due := High(UInt64);
      if Assigned(FArtworkFailures) then
        for URL in Wanted do
          if (not Assigned(FLogoCache) or not FLogoCache.ContainsKey(URL)) and
             FArtworkFailures.TryGetValue(URL,Failure) and (Failure.RetryAt>Tick) then Due := Min(Due,Failure.RetryAt);
      if Due<High(UInt64) then
      begin
        ScheduleArtwork;
        FArtworkResume.Interval := Integer(EnsureRange(Int64(Due-Tick),75,60000));
      end;
    finally Wanted.Free; end;
    Exit;
  end;
  if FStudioSurface.FNav.Active or FStudioSurface.FReflow.Active then
  begin ScheduleArtwork; Exit; end;
  MaybeFillStalkerViewport;
  FArtworkVisible.Clear;
  View := FStudioSurface.GridRect;
  First := Max(0,FStudioSurface.FFirstItem);
  Cols := FStudioSurface.VisibleColumns;
  if not FLibraryGrid.Visible and (FSection<>0) then
  begin Cols := 1; H := FStudioSurface.S(43); end
  else if FStudioSurface.RowFlowEnabled then
    H := FStudioSurface.RowFlowCardHeight+FStudioSurface.S(14)
  else H := FStudioSurface.CardRect(First,Cols).Height+FStudioSurface.S(14);
  Last := Min(FFilteredChannels.Count-1,First+Max(2,View.Height div Max(1,H)+3)*Cols);
  LastVisible := First-1;
  Wanted := TList<string>.Create;
  try
    for var I := First to Last do
    begin
      if not FLibraryGrid.Visible and (FSection<>0) then
      begin
        Card := FStudioSurface.ListRowRect(I);
        if not IntersectRect(Intersection,Card,View) then Continue;
      end
      else if not FStudioSurface.InspectArtworkCard(I,Card,View,Offset) or
              not IntersectRect(Intersection,Card,View) then Continue;
      LastVisible := Max(LastVisible,I);
      SelectArtworkAlternative(FFilteredChannels[I]);
      URL := FFilteredChannels[I].LogoUrl;
      if URL='' then Continue;
      if not FArtworkVisible.ContainsKey(URL) then
      begin FArtworkVisible.Add(URL,True); Wanted.Add(URL); end;
      if Assigned(FLogoCache) and FLogoCache.ContainsKey(URL) then
        FArtworkUse.AddOrSetValue(URL,GetTickCount64);
    end;
    // Exactly one extra row of already loaded artwork. Never trigger VOD
    // network page preloads merely to fetch posters.
    for var I := LastVisible+1 to Min(FFilteredChannels.Count-1,LastVisible+Cols) do
    begin
      if I<First then Continue;
      SelectArtworkAlternative(FFilteredChannels[I]);
      URL := FFilteredChannels[I].LogoUrl;
      if (URL<>'') and not Wanted.Contains(URL) then Wanted.Add(URL);
    end;
    Tick := GetTickCount64; Due := High(UInt64);
    for URL in Wanted do
    begin
      if ArtworkMayRequest(URL) and (FArtworkWorkers<IPTVArtworkWorkerLimit) then EnsureChannelLogoAsync(URL);
      if FArtworkVisible.ContainsKey(URL) and Assigned(FArtworkFailures) and
         FArtworkFailures.TryGetValue(URL,Failure) and (Failure.Failures<=2) and
         (Failure.RetryAt>Tick) and (Failure.RetryAt<Due) then Due := Failure.RetryAt;
    end;
    for URL in FArtworkVisible.Keys do
      if ArtworkIsLoading(URL) then begin FArtworkPulseTimer.Enabled := True; Break; end;
    if (Due<>High(UInt64)) and not FArtworkResume.Enabled then
    begin
      FArtworkResume.Interval := Cardinal(Max(Int64(75),Int64(Due)-Int64(Tick)));
      FArtworkResume.Enabled := True;
    end;
  finally Wanted.Free; end;
end;
procedure TrimArtworkDiskCache(const Directory: string; Expiration: TDateTime;
  const Alive:TFunc<Boolean>);
const Budget:Int64=512*1024*1024; CandidateLimit=4096;
type TEntry=record Name:string; Stamp:TDateTime; Bytes:Int64; end;
var Files:TList<TEntry>; Total:Int64; Entry:TEntry; Search:TSearchRec;
    Started:UInt64; Complete:Boolean;
  function Stopped:Boolean;
  begin Result:=(Assigned(Alive) and not Alive()) or (GetTickCount64-Started>=1000); end;
  procedure SortOldest;
  begin
    Files.Sort(TComparer<TEntry>.Construct(function(const L,R:TEntry):Integer
    begin if L.Stamp<R.Stamp then Result:=-1 else if L.Stamp>R.Stamp then Result:=1 else Result:=0; end));
  end;
begin
  Started:=GetTickCount64; Total:=0; Complete:=False;
  if Stopped then Exit;
  Files:=TList<TEntry>.Create;
  try
    // Incremental enumeration bounds allocations and checks shutdown every file.
    if System.SysUtils.FindFirst(TPath.Combine(Directory,'*.img'),faAnyFile,Search)<>0 then Exit;
    try
      repeat
        if Stopped then Exit;
        if (Search.Attr and faDirectory)<>0 then Continue;
        if not TRegEx.IsMatch(Search.Name,'^[A-Fa-f0-9]{64}\.img$') then Continue;
        try
          Entry.Name:=TPath.Combine(Directory,Search.Name);
          Entry.Bytes:=Search.Size; Entry.Stamp:=TFile.GetLastWriteTimeUtc(Entry.Name);
          if (Entry.Stamp<=Expiration) or (Entry.Bytes>MaxArtworkBytes) then
            if Winapi.Windows.DeleteFile(PChar(Entry.Name)) then Continue;
          Inc(Total,Entry.Bytes); Files.Add(Entry);
          if Files.Count>=CandidateLimit then
          begin
            SortOldest;
            // Retain the oldest candidates; another pass handles unusually huge directories.
            Files.DeleteRange(CandidateLimit div 2,CandidateLimit div 2);
          end;
        except end;
      until System.SysUtils.FindNext(Search)<>0;
      Complete:=True;
    finally System.SysUtils.FindClose(Search); end;
    if Complete and (Total>Budget) and not Stopped then
    begin
      SortOldest;
      for Entry in Files do
      begin
        if (Total<=Budget) or Stopped then Break;
        try
          if (TFile.GetLastWriteTimeUtc(Entry.Name)=Entry.Stamp) and
             (TFile.GetSize(Entry.Name)=Entry.Bytes) and Winapi.Windows.DeleteFile(PChar(Entry.Name)) then
            Dec(Total,Entry.Bytes);
        except end;
      end;
    end;
  finally Files.Free; end;
end;

constructor TArtworkWorker.Create(const Work: TProc<TArtworkWorker>);
begin
  inherited Create(True);
  FWork:=Work;
end;

procedure TArtworkWorker.Execute;
begin
  FWork(Self);
end;

procedure TArtworkWorker.TrackRequest(const Cancel: TProc);
begin
  System.TMonitor.Enter(Self);
  try
    FCancelRequest:=Cancel;
  finally
    System.TMonitor.Exit(Self);
  end;
end;

procedure TArtworkWorker.CancelRequest;
begin
  System.TMonitor.Enter(Self);
  try
    if Assigned(FCancelRequest) then FCancelRequest();
  finally
    System.TMonitor.Exit(Self);
  end;
end;

destructor TArtworkWorker.Destroy;
begin
  inherited;
  Image.Free;
end;

var ArtworkDownloads: Integer = 0;

function TakeDownload: Boolean;
begin
  Result := TInterlocked.Increment(ArtworkDownloads)<=2;
  if not Result then TInterlocked.Decrement(ArtworkDownloads);
end;

procedure TFrmIPTV.EnsureChannelLogoAsync(const AUrl: string);
begin
  if not ArtworkMayRequest(AUrl) then Exit;
  if MediaWorkShouldYield(mwArtwork) then
  begin
    ScheduleArtwork;
    if FArtworkResume<>nil then FArtworkResume.Interval:=750;
    Exit;
  end;
  if FArtworkWorkers>=IPTVArtworkWorkerLimit then Exit; // completion re-scans visible demand
  // No per-image HTTP or disk operation occurs on the UI thread.
  if FLogoCache = nil then FLogoCache := TObjectDictionary<string, TGPImage>.Create([doOwnsValues]);
  if FLogoPending = nil then FLogoPending := TDictionary<string, Boolean>.Create;
  if FLogoCache.ContainsKey(AUrl) or FLogoPending.ContainsKey(AUrl) then Exit;
  if not Assigned(FArtworkFailures) then
    FArtworkFailures := TDictionary<string, TStalkerPageBackoff>.Create;
  var PreviousFailure: TStalkerPageBackoff;
  if FArtworkFailures.TryGetValue(AUrl, PreviousFailure) and
     (GetTickCount64 < PreviousFailure.RetryAt) then Exit;
  if FArtworkWorkers>=IPTVArtworkWorkerLimit then Exit;
  // A slow server never keeps back the pictures that are already here.
  if FArtworkMiss=nil then FArtworkMiss := TDictionary<string,Boolean>.Create;
  if FArtworkMiss.ContainsKey(AUrl) and (ArtworkDownloads>=2) then Exit;

  if (FArtworkTrace = nil) and (GetEnvironmentVariable('VLC_ARTWORK_QA') = '1') then
  begin
    FArtworkTrace := TDictionary<string, string>.Create;
    FArtworkRendered := TDictionary<TIPTVChannel, UInt64>.Create;
  end;
  FLogoPending.Add(AUrl, True);
  Inc(FArtworkWorkers);
  var Epoch := FArtworkEpoch;
  var ImageScope := FStalkerSourceStamp;
  if ImageScope='' then ImageScope := THashSHA2.GetHashString(FRequestURL);
  var RequestKey := ActiveStalkerPageKey;
  if RequestKey='' then RequestKey := 'itv'+#9;
  var ImageHash := THashSHA2.GetHashString(AUrl);
  MeasureEvent('art_request',RequestKey,FArtworkWorkers,0,0,ImageHash);
  if FArtworkTrace <> nil then FArtworkTrace.AddOrSetValue(AUrl, 'Queued');
  var QueuedAt := GetTickCount64;
  var CleanArtwork := QueuedAt>=FArtworkCleanupAt;
  if CleanArtwork then FArtworkCleanupAt := QueuedAt+15*60*1000;
  var WindowAlive: TFunc<Boolean> := FLogoWindowAlive;
  // Reap only already-finished threads; this never waits in a paint/scroll path.
  for var I:=FArtworkThreads.Count-1 downto 0 do
    if FArtworkThreads[I].Delivered and
       (WaitForSingleObject(FArtworkThreads[I].Handle,0)=WAIT_OBJECT_0) then
      FArtworkThreads.Delete(I);
  var RequestOptions:TArray<string>:=nil;
  for var Row in FFilteredChannels do
    if Row.LogoUrl=AUrl then begin RequestOptions:=Copy(Row.PlaybackOptions); Break; end;
  try
  var Worker:=TArtworkWorker.Create(
    procedure(CurrentWorker: TArtworkWorker)
    var
      HTTP: THTTPClient;
      Resp: IHTTPResponse;
      MS: TMemoryStream;
      SA: IStream;
      Img: TGPImage;
    begin
      Img := nil;
      var Started := GetTickCount64;
      var Outcome := 'HTTPError';
      var HttpCode := 0;
      var ByteCount: Int64 := 0;
      var Mime := '';
      var DownloadMs: UInt64 := 0;
      var DecodeMs: UInt64 := 0;
      var DiskInfo := Default(TArtworkDecodeInfo);
      var NetworkInfo := Default(TArtworkDecodeInfo);
      var DiskAttempt := False;
      var NetworkAttempt := False;
      var NetworkDecodeAttempt := False;
      var CacheWriteOK := False;
      var CacheDirectory: string;
      var DiskOnly:=False; var Expiration:TDateTime:=0; var Lane:=False;
      try
      if not WindowAlive() then Exit;
      if GetEnvironmentVariable('VLC_ARTWORK_QA') = '1' then
        CacheDirectory := GetEnvironmentVariable('VLC_ARTWORK_QA_CACHE');
      DiskOnly := TRegEx.IsMatch(AUrl, '^artwork-disk://[A-Fa-f0-9]{64}$');
      if CacheDirectory='' then
      begin
        if DiskOnly then CacheDirectory := IPTVCacheDirectory('iptv-artwork')
        else CacheDirectory := IPTVCacheDirectory('iptv-artwork-v4');
      end;
      var CacheKey := THashSHA2.GetHashString(ImageScope+#0+AUrl);
      if DiskOnly then CacheKey := Copy(AUrl, Length('artwork-disk://') + 1, MaxInt);
      var CacheFile := TPath.Combine(CacheDirectory, CacheKey + '.img');
      Expiration := TTimeZone.Local.ToUniversalTime(Now) - 60;
      try
        if TFile.Exists(CacheFile) and
           (TFile.GetLastWriteTimeUtc(CacheFile) > Expiration) then
        begin
          DiskAttempt := True;
          DiskInfo.Kind := 'unknown'; DiskInfo.Reason := 'DiskReadError'; DiskInfo.NativeStatus := -1;
          DiskInfo.InputBytes := TFile.GetSize(CacheFile);
          var ReadStamp := TFile.GetLastWriteTimeUtc(CacheFile);
          if DiskInfo.InputBytes>MaxArtworkBytes then DiskInfo.Reason := 'ByteLimit'
          else
          begin
            var CachedBytes := TFile.ReadAllBytes(CacheFile);
            if (Length(CachedBytes)>0) and (Length(CachedBytes)<=MaxArtworkBytes) then
            begin
              MS := TMemoryStream.Create;
              SA := TStreamAdapter.Create(MS, soOwned);
              MS.WriteBuffer(CachedBytes[0], Length(CachedBytes));
              MS.Position := 0;
              if not WindowAlive() then raise EAbort.Create('Artwork cancelled');
              Img := DecodeArtwork(SA,MS,DiskInfo);
            end
            else DiskInfo.Reason := 'EmptyOrOversizeDisk';
          end;
          // Never keep a corrupt positive entry. Do not modify the legacy
          // disk-only namespace or a file replaced since this read.
          if (Img=nil) and not DiskOnly and
             (TFile.GetLastWriteTimeUtc(CacheFile)=ReadStamp) and
             (TFile.GetSize(CacheFile)=DiskInfo.InputBytes) then
            Winapi.Windows.DeleteFile(PChar(CacheFile));
        end;
      except
        FreeAndNil(Img);
      end;

      if Img <> nil then Outcome := 'CacheHit';
      if DiskOnly and (Img = nil) then Outcome := 'DiskCacheMiss';
      if (Img = nil) and not DiskOnly then
      begin
        Lane := TakeDownload;
        if not Lane then Outcome := 'Waiting';
      end;
      if Lane then
      begin
        NetworkAttempt := True;
        HTTP := THTTPClient.Create;
        var ReceiveGuard:THTTPReceiveAdapter:=nil;
        try
          HTTP.ConnectionTimeout := 2500;
          HTTP.ResponseTimeout := 3500;
          HTTP.UserAgent := 'VLCModern/1.0';
          HTTP.HandleRedirects:=False;
          for var Option in RequestOptions do
            if StartsText(':http-user-agent=',Option) and
               not TRegEx.IsMatch(Option,'[\x00-\x1f\x7f]') then
              HTTP.UserAgent:=Copy(Option,Length(':http-user-agent=')+1,MaxInt);
          // A bounded image request must not inherit a provider password/cookie
          // or send a referrer to an unrelated image/CDN origin.
          for var Option in RequestOptions do
            if StartsText(':http-referrer=',Option) and
               not TRegEx.IsMatch(Option,'[\x00-\x1f\x7f]') then
            begin
              var Referrer:=Copy(Option,Length(':http-referrer=')+1,MaxInt);
              if IsSameHTTPOrigin(AUrl,Referrer) then HTTP.CustomHeaders['Referer']:=Referrer;
            end;
          try
            var DownloadAt:=GetTickCount64;
            var DownloadDeadline:=DownloadAt+10000;
            ReceiveGuard:=THTTPReceiveAdapter.Create(
              procedure(const Sender:TObject; ContentLength,ReadCount:Int64; var Abort:Boolean)
              begin
                Abort:=Abort or not WindowAlive() or (GetTickCount64>=DownloadDeadline) or
                  (ContentLength>MaxArtworkBytes) or (ReadCount>MaxArtworkBytes);
              end);
            HTTP.OnReceiveData:=ReceiveGuard.Receive;
            MS:=TArtworkDownload.Create(WindowAlive,DownloadDeadline);
            SA := TStreamAdapter.Create(MS, soOwned);
            var RequestURL:=AUrl;
            for var Redirect:=0 to 3 do
            begin
              if not WindowAlive() then raise EAbort.Create('Artwork cancelled');
              if GetTickCount64>=DownloadDeadline then raise EArtworkDeadline.Create('Artwork deadline exceeded');
              MS.Size:=0; MS.Position:=0;
              var Request:=HTTP.GetRequest('GET',RequestURL);
              CurrentWorker.TrackRequest(procedure begin Request.Cancel; end);
              try
                if not WindowAlive() then raise EAbort.Create('Artwork cancelled');
                Resp:=HTTP.Execute(Request,MS);
              finally
                CurrentWorker.TrackRequest(nil);
              end;
              if not Assigned(Resp) or not MatchStr(IntToStr(Resp.StatusCode), ['301','302','303','307','308']) then Break;
              if Redirect=3 then Break;
              var Target:=ResolveCatalogReference(RequestURL,Resp.HeaderValue['Location']);
              if not IsHTTPReference(Target) or
                (StartsText('https://',RequestURL) and not StartsText('https://',Target)) then Break;
              if not IsSameHTTPOrigin(RequestURL,Target) then HTTP.CustomHeaders['Referer']:='';
              RequestURL:=Target;
            end;
            if not WindowAlive() then raise EAbort.Create('Artwork cancelled');
            if GetTickCount64>=DownloadDeadline then raise EArtworkDeadline.Create('Artwork deadline exceeded');
            DownloadMs := GetTickCount64 - DownloadAt;
            ByteCount := MS.Size;
            if Resp<>nil then
            begin
              HttpCode := Resp.StatusCode;
              Mime := LowerCase(Resp.MimeType);
              if StartsStr('image/',Mime) then Mime := 'image'
              else if StartsStr('text/',Mime) then Mime := 'text'
              else if ContainsText(Mime,'json') then Mime := 'json'
              else Mime := 'other';
            end;
            if HttpCode=200 then
            begin
              MS.Position := 0;
              var DecodeAt := GetTickCount64;
              NetworkDecodeAttempt := True;
              Img := DecodeArtwork(SA,MS,NetworkInfo);
              DecodeMs := GetTickCount64 - DecodeAt;
              if Img = nil then Outcome := 'DecodeError' else Outcome := 'Decoded';
              if Img <> nil then
                try
                  if not WindowAlive() then raise EAbort.Create('Artwork cancelled');
                  TDirectory.CreateDirectory(ExtractFileDir(CacheFile));
                  var TempFile := CacheFile + '.' + TPath.GetRandomFileName;
                  try
                    MS.SaveToFile(TempFile);
                    CacheWriteOK := MoveFileEx(PChar(TempFile), PChar(CacheFile),
                      MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
                  finally
                    if TFile.Exists(TempFile) then TFile.Delete(TempFile);
                  end;
                except
                  // A cache write failure does not prevent displaying the artwork.
                end;
            end;
          except
            on E: EArtworkSizeLimit do Outcome := 'SizeLimit';
            on E: EArtworkDeadline do Outcome := 'Timeout';
            on E: EAbort do begin Outcome:='Cancelled'; FreeAndNil(Img); end;
            on E: Exception do
            begin
              if ContainsText(E.Message, 'timeout') or ContainsText(E.Message, 'timed out') then
                Outcome := 'Timeout';
              FreeAndNil(Img);
            end;
          end;
        finally
          HTTP.OnReceiveData:=nil;
          HTTP.Free; ReceiveGuard.Free;
        end;
      end;

      except
        // Even a cache path, client creation or unexpected decode exception
        // must release the worker slot on the UI thread.
        Outcome := 'WorkerError';
        FreeAndNil(Img);
      end;
      if Lane then TInterlocked.Decrement(ArtworkDownloads);
      Resp:=nil;
      SA:=nil;
      if not WindowAlive() then begin Img.Free; Exit; end;
      CurrentWorker.Image:=Img;
      Img:=nil;
      TThread.Queue(CurrentWorker,
        TThreadProcedure(procedure
        begin
          CurrentWorker.Delivered:=True;
          if WindowAlive() then
          begin
            Img:=CurrentWorker.Image;
            CurrentWorker.Image:=nil;
            Dec(FArtworkWorkers);
            if Epoch<>FArtworkEpoch then
            begin
              Img.Free;
              ScheduleArtwork;
              Exit;
            end;
            var WasDecoded := Assigned(Img);
            if WasDecoded then
            begin
              FArtworkFailures.Remove(AUrl);
              CacheDecodedArtwork(AUrl,Img);
              WasDecoded := FLogoCache.ContainsKey(AUrl);
              FArtworkMiss.Remove(AUrl);
            end
            else if Outcome='Waiting' then
            begin
              FArtworkMiss.AddOrSetValue(AUrl,True);
              FLogoPending.Remove(AUrl);
              ScheduleArtwork;
              Exit;
            end
            else
            begin
              var Failure: TStalkerPageBackoff;
              Failure := Default(TStalkerPageBackoff);
              FArtworkFailures.TryGetValue(AUrl, Failure);
              Failure.Failures := Min(100,Failure.Failures+1);
              if (Failure.Failures<=2) and
                 ((Outcome='Timeout') or (HttpCode=429) or (HttpCode>=500) or
                  ((HttpCode=0) and ((Outcome='HTTPError') or (Outcome='WorkerError')))) then
                Failure.RetryAt := GetTickCount64 + UInt64(1000 shl (Failure.Failures-1))
              else
              begin
                // Terminal for this cooldown: no scheduled ten-minute retry
                // and no permanent shimmer. A different same-item candidate
                // is eligible immediately on the next visible-demand scan.
                Failure.Failures := Max(3,Failure.Failures);
                Failure.RetryAt := GetTickCount64 + 10*60*1000;
              end;
              FArtworkFailures.AddOrSetValue(AUrl, Failure);
            end;
            FLogoPending.Remove(AUrl);
            MeasureEvent('art_result',RequestKey,HttpCode,Ord(WasDecoded),
              FArtworkWorkers,ImageHash+':'+Outcome);
            if DiskAttempt then
              MeasureEvent('art_decode',RequestKey,0,0,0,ImageHash+':disk:'+DiskInfo.SafeDetail);
            if NetworkDecodeAttempt then
              MeasureEvent('art_decode',RequestKey,HttpCode,0,0,ImageHash+':network:'+NetworkInfo.SafeDetail+':mime='+Mime);
            if NetworkAttempt then
              MeasureEvent('art_transfer',RequestKey,Integer(ByteCount),Integer(DownloadMs),Integer(DecodeMs),
                ImageHash+':'+Outcome+':cache_write='+BoolToStr(CacheWriteOK,True));
            if not WasDecoded and not FArtworkFailures.ContainsKey(AUrl) then
            begin
              var Limited := Default(TStalkerPageBackoff);
              Limited.Failures := 3; Limited.RetryAt := GetTickCount64+60000;
              FArtworkFailures.Add(AUrl,Limited);
            end;
            if Assigned(FStudioSurface) and (FStudioSurface.FSeriesPane is TSeriesEpisodePane) then
            begin
              var Pane := TSeriesEpisodePane(FStudioSurface.FSeriesPane);
              if Pane.FPosterURL = AUrl then Pane.FPoster.Invalidate;
            end
            else if Assigned(FStudioSurface) and (FStudioSurface.FSeriesPane is TLibraryPane) then
              FStudioSurface.FSeriesPane.Invalidate;
            ScheduleArtwork;
            if FArtworkTrace <> nil then
              FArtworkTrace.AddOrSetValue(AUrl, Format(
                '%s HTTP=%d bytes=%d MIME=%s queue=%dms download=%dms decode=%dms',
                [Outcome, HttpCode, ByteCount, Mime, Started - QueuedAt, DownloadMs, DecodeMs]));
            if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
            if WasDecoded then
            begin
              if Assigned(FFeaturedChannel) and (FFeaturedChannel.LogoUrl = AUrl) then FHeroArt.Invalidate;
              if FLibraryGrid.Visible and not FLibraryScroll.FDragging then
              begin
                var Columns := FLibraryGrid.ColCount;
                var FirstRow := FLibraryGrid.TopRow;
                var LastRow := Min(FLibraryGrid.RowCount - 1,
                  FirstRow + FLibraryGrid.VisibleRowCount);
                for var GridIndex := FirstRow * Columns to
                    Min(FFilteredChannels.Count - 1, (LastRow + 1) * Columns - 1) do
                  if FFilteredChannels[GridIndex].LogoUrl = AUrl then
                  begin
                    var Col := GridIndex mod Columns;
                    if PlayerIsArabic then Col := Columns - 1 - Col;
                    var Cell := FLibraryGrid.CellRect(Col, GridIndex div Columns);
                    InvalidateRect(FLibraryGrid.Handle, @Cell, False);
                  end;
              end;
              if not lstChannels.Visible or lstChannels.FScroll.FDragging then Exit;
              var First := Max(0, lstChannels.TopIndex);
              var Last := Min(FFilteredChannels.Count - 1, First +
                lstChannels.ClientHeight div Max(1, lstChannels.ItemHeight));
              for var Index := First to Last do
                if FFilteredChannels[Index].LogoUrl = AUrl then
                begin
                  var Row := lstChannels.ItemRect(Index);
                  InvalidateRect(lstChannels.Handle, @Row, False);
                end;
            end;
          end;
        end));
      // The decoded result is already queued. Cleanup cannot delay its display.
      if CleanArtwork and not DiskOnly and WindowAlive() then
        try TrimArtworkDiskCache(CacheDirectory,Expiration,WindowAlive); except end;
    end);
  Worker.FreeOnTerminate:=False;
  FArtworkThreads.Add(Worker);
  try
    Worker.Start;
  except
    FArtworkThreads.Remove(Worker);
    raise;
  end;
  except
    Dec(FArtworkWorkers);
    FLogoPending.Remove(AUrl);
    var Failure := Default(TStalkerPageBackoff);
    Failure.Failures := 3; Failure.RetryAt := GetTickCount64+60000;
    FArtworkFailures.AddOrSetValue(AUrl,Failure);
  end;
end;

{$I IPTVActions.inc}
{$I IPTVCoreActions.inc}
{$I IPTVAccountPane.inc}
{$I IPTVLibraryPane.inc}
{$I IPTVLibraryExtras.inc}
{$I IPTVGuideRuntime.inc}
{$I PremiumIPTVLibraryActions.inc}
{$I IPTVProviderActions.inc}
{$I IPTVSubscriptionRuntime.inc}
{$I ClosureIPTVCatalogActions.inc}

initialization
  RegisterClass(TIPTVListBox);

end.

