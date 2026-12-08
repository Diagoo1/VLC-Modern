unit IPTVLibraryDB;

interface

uses System.SysUtils, IPTVSQLite, IPTVCatalogSupport;

const
  LibraryApplicationID = 1229997142;
  LibrarySchemaVersion = 2;

type
  TLibraryEntry = record
    SourceKey, ItemKey, ProviderID, CategoryKey, Kind, Title, Group: string;
    AddedUTC: Int64;
    Radio, Favorite: Boolean;
    PositionMS, RemainingMS: Int64;
    CanonicalKey, SeriesKey: string;
    SeasonNumber, EpisodeNumber, TMDBID, Year, IdentityConfidence: Integer;
    DurationMS, LastPlayedUTC: Int64;
    Watchlist, Watched, Missing: Boolean;
    // Card data only; playback locators remain in their encrypted page store.
    Artwork, TvgID, Synopsis, RatingSource, ContainerExtension: string;
    ArtworkCandidates: TArray<string>;
    Capabilities: TIPTVMediaCapabilities;
    PlaybackOptions: TArray<string>;
    Rating: Double;
    QualityRank: Integer;
    RowID: Int64;
    HistoryOrder: Int64; // legacy order may be negative; never a fabricated UTC date
    NormalizedTitle: string;
  end;
  // Append new values only: callers and existing fixtures retain the old ordinals.
  TLibraryMode = (lmSearch, lmFavorites, lmRecentlyAdded, lmContinueWatching,
    lmRadio, lmWatchlist, lmHistory, lmUnwatched, lmRecommendations);
  TLibraryResult = record
    Entries: TArray<TLibraryEntry>;
    CachedMatches, ReadSources: Integer;
    PartialCoverage, HasMore: Boolean;
    NextOffset: Integer;
    Backend, ErrorText: string;
  end;
  TLibraryCursor = record
    Valid: Boolean;
    Sort: Integer;
    Title: string;
    RowID, Rank: Int64;
  end;
  TLibraryCatalogQuery = record
    Scope, Kind, CategoryKey, Search, ProfileID: string;
    Limit: Integer;
    Offset: Int64;
    Sort: Integer; // 0 provider order, 1 title, 2 title descending, 3 rating/quality
    Mode: TLibraryMode;
    MinRating: Double;
    QualityRank: Integer;
    ExactCategory, RestrictCategories: Boolean;
    GroupChannels:Boolean; // Live TV only: verified canonical groups before LIMIT
    AllowedCategories: TArray<string>;
    Cursor: TLibraryCursor;
  end;
  TLibraryCatalogPage = record
    Entries: TArray<TLibraryEntry>;
    VariantCounts:TArray<Integer>; // parallel to Entries; source rows remain unchanged
    NextCursor: TLibraryCursor;
    HasMore: Boolean;
    Offset: Int64;
    Backend, ErrorText: string;
  end;
  TLibraryCatalogCount = record
    CachedCount, TotalCount, LastCompleteUTC: Int64;
    RawCachedCount,RawTotalCount:Int64;
    Grouped:Boolean;
    Complete, Stale: Boolean;
    // True when CountLimit capped a filtered count: CachedCount is a lower
    // bound (shown as "N+") and an exact count should follow.
    Estimated: Boolean;
  end;
  TLibraryCategory = record
    SourceKey, Kind, CategoryKey, Title: string;
    CachedCount, TotalCount, LastCompleteUTC: Int64;
    Complete, Stale, SourceComplete, CardMetadataReady: Boolean;
  end;
  TLibraryProfile = record
    ID, Name: string;
  end;
  TLibraryBookmark = record
    ID, PositionMS: Int64;
    LabelText: string;
  end;
  TLibraryTrackPreferences = record
    AudioLanguage, SubtitleLanguage: string;
    AudioTrack, SubtitleTrack: Integer;
    SubtitlesDisabled: Boolean;
  end;
  TLibraryStateDelta = record
    ProfileID, ItemKey: string;
    HasFavorite, Favorite, HasWatchlist, Watchlist: Boolean;
    HasWatched, Watched, HasProgress, Completed, ProgressWins: Boolean;
    PositionMS, DurationMS: Int64;
  end;
  TLibraryDatabase = class
  private
    FConnection: TSQLiteConnection;
    FHasFTS: Boolean;
    procedure InitializeSchema;
    function ReadEntry(Statement: TSQLiteStatement): TLibraryEntry;
    function ReadCardEntry(Statement: TSQLiteStatement): TLibraryEntry;
    procedure EnsureProfile(const ProfileID: string);
    procedure RetirePreviousState(const ItemKey, OldCanonical, OldTitle: string);
    procedure CheckCatalogQuery(const Request: TLibraryCatalogQuery);
    function CatalogWhereSQL(const Request: TLibraryCatalogQuery; WithCursor: Boolean): string;
    function CatalogGroupRowsSQL(const Request:TLibraryCatalogQuery):string;
    function CatalogGroupCacheKey(const Request:TLibraryCatalogQuery):string;
    function FindCatalogGroupCache(const Key:string):Integer;
    procedure PrepareCatalogGroupCache(const Request:TLibraryCatalogQuery;const Key:string);
    procedure BindCatalogQuery(Statement: TSQLiteStatement; const Request: TLibraryCatalogQuery; ForPage: Boolean);
    function CatalogComplete(const Scope, Kind: string): Boolean;
  public
    constructor Create(const Cancel: TFunc<Boolean> = nil; const FileName: string = '');
    destructor Destroy; override;
    function GetMeta(const Key: string): string;
    procedure SetMeta(const Key, Value: string);
    function BeginSnapshot(const Scope, Kind: string): string;
    procedure SaveBatch(const Scope: string; const Entries: TArray<TLibraryEntry>;
      const Snapshot: string = ''; OnlyNew: Boolean = False);
    procedure FinishSnapshot(const Scope, Kind, Snapshot: string; Successful: Boolean;
      const IncompleteKinds: TArray<string> = nil);
    procedure SaveSnapshot(const Scope, Kind: string; const Entries: TArray<TLibraryEntry>;
      CompleteSnapshot: Boolean; OnlyNew: Boolean = False);
    function QueryPage(const Scopes: TArray<string>; const Search: string; Mode: TLibraryMode;
      const ProfileID: string; Limit, Offset: Integer): TLibraryResult;
    // Worker-only, bounded page DTOs. Totals deliberately have their own call.
    function CatalogPage(const Request: TLibraryCatalogQuery): TLibraryCatalogPage;
    function CatalogCount(const Request: TLibraryCatalogQuery; CountLimit: Int64 = 0): TLibraryCatalogCount;
    function CategoryCounts(const Scope, Kind: string): TArray<TLibraryCategory>;
    function SourceTitlesComplete(const Scope: string): Boolean;
    function ReadPage(const Scope: string; AfterRowID: Int64; Limit: Integer;
      out NextRowID: Int64): TArray<TLibraryEntry>;
    function SourceExists(const Scope: string): Boolean;
    function LoadStates(const ProfileID: string; const Keys: TArray<string>): TArray<TLibraryEntry>;
    function GetState(const ProfileID, ItemKey: string): TLibraryEntry;
    function FindItem(const SourceKey, ItemKey, ProfileID: string; out Entry: TLibraryEntry): Boolean;
    procedure SetMetadataMatch(const ItemKey: string; TMDBID: Integer; const Kind: string);
    procedure ClearMetadataMatch(const ItemKey: string);
    function MetadataMatch(const ItemKey, Kind: string): Integer;
    function Profiles: TArray<TLibraryProfile>;
    function CreateProfile(const Name: string): string;
    function ActiveProfile: string;
    procedure SetActiveProfile(const ID: string);
    procedure SetFavorite(const ProfileID, ItemKey: string; Value: Boolean);
    procedure SetWatchlist(const ProfileID, ItemKey: string; Value: Boolean);
    procedure SetWatched(const ProfileID, ItemKey: string; Value: Boolean);
    procedure ApplyState(const Delta: TLibraryStateDelta);
    // A recovery receipt and its whole bounded batch commit atomically.
    procedure ApplyStateBatch(const Deltas: TArray<TLibraryStateDelta>;
      const RecoveryReceipt: string = '');
    procedure SaveProgress(const ProfileID, ItemKey: string; PositionMS, DurationMS: Int64;
      Completed: Boolean = False);
    procedure RecordView(const ProfileID, ItemKey: string);
    procedure ImportHistoryOrder(const ProfileID: string; const Keys: TArray<string>);
    procedure MapLegacyHistory(const LegacyKey, ItemKey: string);
    procedure MapLegacyHistoryBatch(const LegacyKeys, ItemKeys: TArray<string>);
    function AddBookmark(const ProfileID, ItemKey: string; PositionMS: Int64; const LabelText: string): Int64;
    function Bookmarks(const ProfileID, ItemKey: string): TArray<TLibraryBookmark>;
    procedure DeleteBookmark(const ProfileID: string; BookmarkID: Int64);
    procedure SaveTrackPreferences(const ProfileID, ItemKey: string; const Value: TLibraryTrackPreferences);
    function TrackPreferences(const ProfileID, ItemKey: string): TLibraryTrackPreferences;
    function NextEpisode(const ProfileID, SeriesKey: string; Season, Episode: Integer;
      out Entry: TLibraryEntry): Boolean;
    function Alternatives(const Entry: TLibraryEntry; const Scopes: TArray<string>;
      VerifiedOnly: Boolean = True): TArray<TLibraryEntry>;
    function IntegrityCheck: Boolean;
    property Connection: TSQLiteConnection read FConnection;
    property HasFTS: Boolean read FHasFTS;
  end;

function LibraryDatabasePath: string;
function ValidLibraryKey(const Value: string): Boolean;
function NormalizeLibraryText(const Value: string): string;
function CanonicalContentKey(const Entry: TLibraryEntry; out Confidence: Integer): string;

implementation

uses System.Classes, System.Character, System.DateUtils, System.Generics.Collections, System.SyncObjs,
  System.Hash, System.IOUtils, System.Math, System.RegularExpressions, System.JSON,
  System.NetEncoding, PlayerPaths, PlaylistSource;

const
  // QA extracts these actual SQL constants; do not maintain a second test schema.
  LibrarySchemaSQL =
    'CREATE TABLE IF NOT EXISTS library_meta(key TEXT PRIMARY KEY,value TEXT NOT NULL);' +
    'CREATE TABLE IF NOT EXISTS sources(source_key TEXT PRIMARY KEY,complete INTEGER NOT NULL DEFAULT 0,last_sync INTEGER NOT NULL DEFAULT 0);' +
    'CREATE TABLE IF NOT EXISTS source_sections(source_key TEXT NOT NULL,kind TEXT NOT NULL,complete INTEGER NOT NULL DEFAULT 0,last_sync INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(source_key,kind));' +
    'CREATE TABLE IF NOT EXISTS sync_runs(token TEXT PRIMARY KEY,source_key TEXT NOT NULL,kind TEXT NOT NULL,started_utc INTEGER NOT NULL);' +
    'CREATE UNIQUE INDEX IF NOT EXISTS one_sync_per_section ON sync_runs(source_key,kind);' +
    'CREATE TABLE IF NOT EXISTS items(row_id INTEGER PRIMARY KEY,source_key TEXT NOT NULL,item_key TEXT NOT NULL UNIQUE,provider_id TEXT NOT NULL,category_key TEXT NOT NULL,kind TEXT NOT NULL,title TEXT NOT NULL,normalized_title TEXT NOT NULL,group_text TEXT NOT NULL,normalized_group TEXT NOT NULL,added_utc INTEGER NOT NULL DEFAULT 0,radio INTEGER NOT NULL DEFAULT 0,canonical_key TEXT NOT NULL DEFAULT '''',confidence INTEGER NOT NULL DEFAULT 0,series_key TEXT NOT NULL DEFAULT '''',season INTEGER NOT NULL DEFAULT -1,episode INTEGER NOT NULL DEFAULT -1,tmdb_id INTEGER NOT NULL DEFAULT 0,provider_tmdb_id INTEGER NOT NULL DEFAULT 0,year INTEGER NOT NULL DEFAULT 0,missing INTEGER NOT NULL DEFAULT 0,seen_token TEXT NOT NULL DEFAULT '''');' +
    'CREATE INDEX IF NOT EXISTS items_scope_page ON items(source_key,row_id);' +
    'CREATE INDEX IF NOT EXISTS items_scope_title ON items(source_key,missing,normalized_title,row_id);' +
    'CREATE INDEX IF NOT EXISTS items_title ON items(normalized_title,row_id);' +
    'CREATE INDEX IF NOT EXISTS items_added ON items(added_utc DESC,row_id);' +
    'CREATE INDEX IF NOT EXISTS items_canonical ON items(canonical_key,confidence,missing);' +
    'CREATE INDEX IF NOT EXISTS items_episodes ON items(series_key,season,episode,missing);' +
    'CREATE INDEX IF NOT EXISTS items_groups ON items(normalized_group,missing,added_utc DESC);' +
    'CREATE TABLE IF NOT EXISTS metadata_overrides(item_key TEXT PRIMARY KEY,kind TEXT NOT NULL,tmdb_id INTEGER NOT NULL,updated_utc INTEGER NOT NULL);' +
    'CREATE TABLE IF NOT EXISTS profiles(profile_id TEXT PRIMARY KEY,name TEXT NOT NULL,created_utc INTEGER NOT NULL);' +
    'INSERT OR IGNORE INTO profiles VALUES(''default'',''Default'',0);' +
    'CREATE TABLE IF NOT EXISTS user_state(profile_id TEXT NOT NULL,item_key TEXT NOT NULL,favorite INTEGER NOT NULL DEFAULT 0,watchlist INTEGER NOT NULL DEFAULT 0,watched INTEGER NOT NULL DEFAULT 0,position_ms INTEGER NOT NULL DEFAULT 0,duration_ms INTEGER NOT NULL DEFAULT 0,last_played INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(profile_id,item_key),FOREIGN KEY(profile_id) REFERENCES profiles(profile_id) ON DELETE CASCADE);' +
    'CREATE INDEX IF NOT EXISTS state_favorites ON user_state(profile_id,favorite,item_key);' +
    'CREATE INDEX IF NOT EXISTS state_watchlist ON user_state(profile_id,watchlist,item_key);' +
    'CREATE INDEX IF NOT EXISTS state_recent ON user_state(profile_id,last_played DESC,item_key);' +
    'CREATE TABLE IF NOT EXISTS bookmarks(bookmark_id INTEGER PRIMARY KEY,profile_id TEXT NOT NULL,item_key TEXT NOT NULL,position_ms INTEGER NOT NULL,label TEXT NOT NULL,FOREIGN KEY(profile_id) REFERENCES profiles(profile_id) ON DELETE CASCADE);' +
    'CREATE INDEX IF NOT EXISTS bookmarks_owner ON bookmarks(profile_id,item_key,position_ms);' +
    'CREATE TABLE IF NOT EXISTS track_preferences(profile_id TEXT NOT NULL,item_key TEXT NOT NULL,audio_language TEXT NOT NULL,subtitle_language TEXT NOT NULL,audio_track INTEGER NOT NULL,subtitle_track INTEGER NOT NULL,subtitles_disabled INTEGER NOT NULL,PRIMARY KEY(profile_id,item_key),FOREIGN KEY(profile_id) REFERENCES profiles(profile_id) ON DELETE CASCADE);' +
    'CREATE TABLE IF NOT EXISTS retired_state(retirement_id TEXT NOT NULL,profile_id TEXT NOT NULL,item_key TEXT NOT NULL,canonical_key TEXT NOT NULL,title TEXT NOT NULL,retired_utc INTEGER NOT NULL,favorite INTEGER NOT NULL,watchlist INTEGER NOT NULL,watched INTEGER NOT NULL,position_ms INTEGER NOT NULL,duration_ms INTEGER NOT NULL,last_played INTEGER NOT NULL,PRIMARY KEY(retirement_id,profile_id));' +
    'CREATE TABLE IF NOT EXISTS retired_bookmarks(retirement_id TEXT NOT NULL,profile_id TEXT NOT NULL,item_key TEXT NOT NULL,bookmark_id INTEGER NOT NULL,position_ms INTEGER NOT NULL,label TEXT NOT NULL,PRIMARY KEY(retirement_id,bookmark_id));' +
    'CREATE TABLE IF NOT EXISTS retired_tracks(retirement_id TEXT NOT NULL,profile_id TEXT NOT NULL,item_key TEXT NOT NULL,audio_language TEXT NOT NULL,subtitle_language TEXT NOT NULL,audio_track INTEGER NOT NULL,subtitle_track INTEGER NOT NULL,subtitles_disabled INTEGER NOT NULL,PRIMARY KEY(retirement_id,profile_id));';
  // Version 1 remains the creation base so migration and upgrades execute the
  // exact same DDL. No triggers are installed (native restore rejects scripts).
  LibraryMigration2SQL =
    'ALTER TABLE items ADD COLUMN artwork_payload TEXT NOT NULL DEFAULT '''';' +
    'ALTER TABLE items ADD COLUMN artwork_digest TEXT NOT NULL DEFAULT '''';' +
    'ALTER TABLE items ADD COLUMN tvg_id TEXT NOT NULL DEFAULT '''';' +
    'ALTER TABLE items ADD COLUMN rating_milli INTEGER NOT NULL DEFAULT 0;' +
    'ALTER TABLE items ADD COLUMN quality_rank INTEGER NOT NULL DEFAULT 1;' +
    'ALTER TABLE items ADD COLUMN synopsis TEXT NOT NULL DEFAULT '''';' +
    'ALTER TABLE items ADD COLUMN rating_source TEXT NOT NULL DEFAULT '''';' +
    'ALTER TABLE items ADD COLUMN container_extension TEXT NOT NULL DEFAULT '''';' +
    'CREATE TABLE catalog_counts(source_key TEXT NOT NULL,kind TEXT NOT NULL,category_key TEXT NOT NULL,title TEXT NOT NULL,cached_count INTEGER NOT NULL DEFAULT 0 CHECK(cached_count>=0),complete_count INTEGER NOT NULL DEFAULT -1,last_complete_utc INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(source_key,kind,category_key)) WITHOUT ROWID;' +
    'CREATE TABLE library_legacy_history(profile_id TEXT NOT NULL,item_key TEXT NOT NULL,ordinal INTEGER NOT NULL CHECK(ordinal>0),PRIMARY KEY(profile_id,item_key),FOREIGN KEY(profile_id) REFERENCES profiles(profile_id) ON DELETE CASCADE) WITHOUT ROWID;' +
    'CREATE INDEX legacy_history_item ON library_legacy_history(item_key);' +
    'CREATE TABLE retired_legacy_history(retirement_id TEXT NOT NULL,profile_id TEXT NOT NULL,item_key TEXT NOT NULL,ordinal INTEGER NOT NULL,canonical_key TEXT NOT NULL,title TEXT NOT NULL,retired_utc INTEGER NOT NULL,PRIMARY KEY(retirement_id,profile_id)) WITHOUT ROWID;' +
    'CREATE INDEX items_catalog_title ON items(source_key,kind,missing,category_key,normalized_title,row_id);' +
    'CREATE INDEX items_section_title ON items(source_key,kind,missing,normalized_title,row_id,category_key);' +
    'DROP INDEX items_scope_page;' +
    'CREATE INDEX items_scope_page ON items(source_key,row_id,kind,missing,category_key);' +
    'DROP INDEX items_scope_title;' +
    'CREATE INDEX items_scope_title ON items(source_key,missing,normalized_title,row_id,kind,category_key);' +
    'CREATE INDEX items_catalog_order ON items(source_key,kind,missing,category_key,row_id);' +
    'CREATE INDEX items_catalog_rating ON items(source_key,kind,missing,rating_milli DESC,row_id);' +
    'CREATE INDEX items_catalog_quality ON items(source_key,kind,missing,quality_rank DESC,row_id);' +
    'UPDATE source_sections SET complete=1,last_sync=(SELECT last_sync FROM sources s WHERE s.source_key=source_sections.source_key) WHERE source_key IN (SELECT source_key FROM sources WHERE complete=1);' +
    'INSERT INTO catalog_counts(source_key,kind,category_key,title,cached_count,complete_count,last_complete_utc) ' +
    'SELECT i.source_key,i.kind,i.category_key,MIN(i.group_text),COUNT(*),' +
    'CASE WHEN COALESCE(s.complete,0)=1 OR COALESCE(k.complete,0)=1 THEN COUNT(*) ELSE -1 END,' +
    'CASE WHEN COALESCE(s.complete,0)=1 THEN s.last_sync WHEN COALESCE(k.complete,0)=1 THEN k.last_sync ELSE 0 END ' +
    'FROM items i LEFT JOIN sources s ON s.source_key=i.source_key LEFT JOIN source_sections k ON k.source_key=i.source_key AND k.kind=i.kind ' +
    'WHERE i.missing=0 GROUP BY i.source_key,i.kind,i.category_key;';
  LibraryCatalogFieldsSQL =
    ',i.row_id,i.normalized_title,i.artwork_payload,i.tvg_id,i.rating_milli,i.quality_rank,i.synopsis,i.rating_source,i.container_extension ';
  LibraryCatalogRowsFromSQL = 'FROM items i ';
  LibraryChannelGroupKeySQL =
    'CASE WHEN i.kind=''Live TV'' AND i.confidence>=2 AND i.canonical_key<>'''' '+
    'THEN ''canonical:''||i.canonical_key||'':''||i.radio ELSE ''row:''||i.row_id END';
  LibraryLiveIdentityUpgradeSQL =
    'UPDATE items SET canonical_key=''source-epg:''||source_key||'':''||tvg_id,confidence=2 '+
    'WHERE kind=''Live TV'' AND confidence<2 AND length(tvg_id) BETWEEN 1 AND 511 '+
    'AND instr(tvg_id,char(0))=0 AND tvg_id NOT GLOB ''*[''||char(1)||''-''||char(31)||char(127)||'']*'';';
  LibraryGroupCacheSchemaSQL =
    'CREATE TABLE IF NOT EXISTS channel_group_cache(slot INTEGER PRIMARY KEY CHECK(slot IN (1,2)),signature TEXT NOT NULL,revision TEXT NOT NULL,group_count INTEGER NOT NULL,raw_count INTEGER NOT NULL,built_utc INTEGER NOT NULL);'+
    'CREATE TABLE IF NOT EXISTS channel_group_rows(slot INTEGER NOT NULL,ordinal INTEGER NOT NULL,row_id INTEGER NOT NULL,variant_count INTEGER NOT NULL,PRIMARY KEY(slot,ordinal)) WITHOUT ROWID;'+
    'CREATE UNIQUE INDEX IF NOT EXISTS channel_group_row_identity ON channel_group_rows(slot,row_id);';
  LibraryCatalogHistoryFromSQL =
    'FROM (SELECT item_key FROM user_state WHERE profile_id=?1 AND last_played>0 UNION SELECT item_key FROM library_legacy_history WHERE profile_id=?1) viewed JOIN items i ON i.item_key=viewed.item_key ';
  LibraryCatalogStateJoinSQL = 'LEFT JOIN user_state u ON u.item_key=i.item_key AND u.profile_id=?1 ';
  LibraryCatalogHistoryJoinSQL = 'LEFT JOIN library_legacy_history h ON h.item_key=i.item_key AND h.profile_id=?1 ';
  LibraryCatalogHistoryFilterSQL = 'AND (u.last_played>0 OR h.ordinal>0) ';
  LibraryCatalogHistoryOrderSQL = 'ORDER BY COALESCE(NULLIF(u.last_played,0),-h.ordinal,0) DESC,i.row_id ';
  LibraryCatalogHistoryAfterSQL = 'AND (COALESCE(NULLIF(u.last_played,0),-h.ordinal,0)<?12 OR (COALESCE(NULLIF(u.last_played,0),-h.ordinal,0)=?12 AND i.row_id>?11)) ';
  LibraryLegacyHistoryInsertSQL = 'INSERT OR IGNORE INTO library_legacy_history(profile_id,item_key,ordinal) VALUES(?1,?2,?3)';
  LibraryLegacyHistoryMapSQL =
    'INSERT INTO library_legacy_history(profile_id,item_key,ordinal) SELECT profile_id,?2,ordinal FROM library_legacy_history WHERE item_key=?1 ' +
    'AND NOT EXISTS(SELECT 1 FROM library_meta WHERE key=''legacy_recent_block:''||?2) ' +
    'AND EXISTS(SELECT 1 FROM items WHERE item_key=?2 AND missing=0) ' +
    'ON CONFLICT(profile_id,item_key) DO NOTHING';
  LibraryCatalogOuterFromSQL =
    'FROM catalog_page p JOIN items i ON i.row_id=p.row_id LEFT JOIN user_state u ON u.item_key=i.item_key AND u.profile_id=?1 ';
  LibraryCardWriteSQL =
    'UPDATE items SET artwork_payload=CASE WHEN ?2='''' THEN artwork_payload ELSE ?2 END,' +
    'artwork_digest=CASE WHEN ?3='''' THEN artwork_digest ELSE ?3 END,' +
    'tvg_id=CASE WHEN ?4='''' THEN tvg_id ELSE ?4 END,rating_milli=CASE WHEN ?5=0 THEN rating_milli ELSE ?5 END,' +
    'quality_rank=?6,synopsis=CASE WHEN ?7='''' THEN synopsis ELSE ?7 END,' +
    'rating_source=CASE WHEN ?8='''' THEN rating_source ELSE ?8 END,' +
    'container_extension=CASE WHEN ?9='''' THEN container_extension ELSE ?9 END WHERE item_key=?1';
  LibraryCategoryDeltaSQL =
    'INSERT INTO catalog_counts(source_key,kind,category_key,title,cached_count,complete_count,last_complete_utc) VALUES(?1,?2,?3,?4,?5,' +
    'CASE WHEN COALESCE((SELECT last_sync FROM source_sections WHERE source_key=?1 AND kind=?2),(SELECT last_sync FROM source_sections WHERE source_key=?1 AND kind=''''),0)>0 THEN 0 ELSE -1 END,' +
    'COALESCE((SELECT last_sync FROM source_sections WHERE source_key=?1 AND kind=?2),(SELECT last_sync FROM source_sections WHERE source_key=?1 AND kind=''''),0)) ' +
    'ON CONFLICT(source_key,kind,category_key) DO UPDATE SET cached_count=catalog_counts.cached_count+excluded.cached_count,title=CASE WHEN excluded.title='''' THEN catalog_counts.title ELSE excluded.title END';
  LibraryCategoryRemoveSQL =
    'UPDATE catalog_counts SET cached_count=cached_count-1 WHERE source_key=?1 AND kind=?2 AND category_key=?3';
  LibraryCategoryRecountSQL =
    'INSERT INTO catalog_counts(source_key,kind,category_key,title,cached_count) ' +
    'SELECT source_key,kind,category_key,MIN(group_text),COUNT(*) FROM items ' +
    'WHERE source_key=?1 AND (?2='''' OR kind=?2) AND missing=0 GROUP BY source_key,kind,category_key ' +
    'ON CONFLICT(source_key,kind,category_key) DO UPDATE SET title=excluded.title,cached_count=excluded.cached_count';
  LibraryCategorySelectSQL =
    'SELECT c.kind,c.category_key,c.title,c.cached_count,c.complete_count,c.last_complete_utc,' +
    'COALESCE(k.complete,s.complete,0),COALESCE(s.complete,0),COALESCE(m.value=''1'',0) ' +
    'FROM catalog_counts c LEFT JOIN sources s ON s.source_key=c.source_key ' +
    'LEFT JOIN source_sections k ON k.source_key=c.source_key AND k.kind=c.kind ' +
    'LEFT JOIN library_meta m ON m.key=''catalog_cards_v2:''||c.source_key ' +
    'WHERE c.source_key=?1 AND (?2='''' OR c.kind=?2) AND (c.cached_count>0 OR c.complete_count>0) ' +
    'ORDER BY c.kind,c.title,c.category_key';
  LibraryCatalogCountSelectSQL =
    'SELECT COALESCE(SUM(c.cached_count),0),COALESCE(SUM(CASE WHEN c.complete_count<0 THEN 1 ELSE 0 END),0),' +
    'COALESCE(SUM(CASE WHEN c.complete_count<0 THEN 0 ELSE c.complete_count END),0),COALESCE(MIN(c.last_complete_utc),0),' +
    'COUNT(*),COALESCE(MIN(COALESCE(k.complete,s.complete,0)),0) FROM catalog_counts c ' +
    'LEFT JOIN sources s ON s.source_key=c.source_key LEFT JOIN source_sections k ON k.source_key=c.source_key AND k.kind=c.kind ' +
    'WHERE c.source_key=?1 ';
  LibraryCatalogBaseWhereSQL =
    'WHERE i.source_key=?2 AND i.missing=0 ';
  LibraryCatalogTitleAfterSQL = 'AND (i.normalized_title,i.row_id)>(?10,?11) ';
  LibraryCatalogTitleBeforeSQL = 'AND i.normalized_title<=?10 AND (i.normalized_title<?10 OR i.row_id>?11) ';
  LibraryCatalogRatingAfterSQL = 'AND i.rating_milli<=?12 AND (i.rating_milli<?12 OR i.row_id>?11) ';
  LibraryCatalogQualityAfterSQL = 'AND i.quality_rank<=?12 AND (i.quality_rank<?12 OR i.row_id>?11) ';
  LibraryFTSSQL = 'CREATE VIRTUAL TABLE IF NOT EXISTS items_fts USING fts5(item_key UNINDEXED,normalized_title,normalized_group,tokenize=''unicode61 remove_diacritics 2'',prefix=''2 3 4'');';
  LibrarySelectSQL =
    'SELECT i.source_key,i.item_key,i.provider_id,i.category_key,i.kind,i.title,i.group_text,i.added_utc,i.radio,' +
    'COALESCE(u.favorite,0),COALESCE(u.position_ms,0),COALESCE(u.duration_ms,0),i.canonical_key,i.series_key,i.season,i.episode,i.tmdb_id,i.year,i.confidence,' +
    'COALESCE(u.last_played,0),COALESCE(u.watchlist,0),COALESCE(u.watched,0),i.missing ';
  LibraryUpsertSQL =
    'INSERT INTO items(source_key,item_key,provider_id,category_key,kind,title,normalized_title,group_text,normalized_group,added_utc,radio,canonical_key,confidence,series_key,season,episode,tmdb_id,year,missing,seen_token,provider_tmdb_id)' +
    'VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,0,?19,?20)' +
    'ON CONFLICT(item_key) DO UPDATE SET provider_id=excluded.provider_id,category_key=excluded.category_key,kind=excluded.kind,title=excluded.title,normalized_title=excluded.normalized_title,group_text=excluded.group_text,normalized_group=excluded.normalized_group,added_utc=excluded.added_utc,radio=excluded.radio,canonical_key=excluded.canonical_key,confidence=excluded.confidence,series_key=excluded.series_key,season=excluded.season,episode=excluded.episode,tmdb_id=excluded.tmdb_id,provider_tmdb_id=CASE WHEN excluded.provider_tmdb_id>0 THEN excluded.provider_tmdb_id ELSE items.provider_tmdb_id END,year=excluded.year,missing=0,seen_token=CASE WHEN excluded.seen_token='''' THEN items.seen_token ELSE excluded.seen_token END ' +
    'WHERE items.source_key=excluded.source_key;';
  LibraryRetireStateSQL = 'INSERT INTO retired_state SELECT ?1,profile_id,item_key,?3,?4,?5,favorite,watchlist,watched,position_ms,duration_ms,last_played FROM user_state WHERE item_key=?2';
  LibraryRetireBookmarksSQL = 'INSERT INTO retired_bookmarks SELECT ?1,profile_id,item_key,bookmark_id,position_ms,label FROM bookmarks WHERE item_key=?2';
  LibraryRetireTracksSQL = 'INSERT INTO retired_tracks SELECT ?1,profile_id,item_key,audio_language,subtitle_language,audio_track,subtitle_track,subtitles_disabled FROM track_preferences WHERE item_key=?2';
  LibraryFavoritesFilterSQL = 'AND u.favorite=1 ';
  LibraryRecentFilterSQL = 'AND i.added_utc>0 AND i.kind<>''Live TV'' ';
  LibraryContinueFilterSQL = 'AND u.position_ms>0 AND u.duration_ms>u.position_ms AND u.watched=0 ';
  LibraryRadioFilterSQL = 'AND i.radio=1 ';
  LibraryWatchlistFilterSQL = 'AND u.watchlist=1 ';
  LibraryHistoryFilterSQL = 'AND u.last_played>0 ';
  LibraryUnwatchedFilterSQL = 'AND COALESCE(u.watched,0)=0 AND i.kind<>''Live TV'' ';
  LibraryRecommendationsFilterSQL =
    'AND COALESCE(u.watched,0)=0 AND i.kind<>''Live TV'' AND i.normalized_group IN ' +
    '(SELECT k.normalized_group FROM user_state s JOIN items k ON k.item_key=s.item_key ' +
    'WHERE s.profile_id=?1 AND (s.last_played>0 OR s.favorite=1) AND k.normalized_group<>'''' ' +
    'GROUP BY k.normalized_group ORDER BY COUNT(*) DESC LIMIT 8) ';
  LibraryPageFromSQL = 'FROM items i LEFT JOIN user_state u ON u.item_key=i.item_key AND u.profile_id=?1 ';
  LibraryTitlePageFromSQL = 'FROM items i INDEXED BY items_title LEFT JOIN user_state u ON u.item_key=i.item_key AND u.profile_id=?1 ';
  LibraryAddedPageFromSQL = 'FROM items i INDEXED BY items_added LEFT JOIN user_state u ON u.item_key=i.item_key AND u.profile_id=?1 ';
  LibraryFTSJoinSQL = 'JOIN items_fts f ON f.rowid=i.row_id ';
  LibraryFTSFilterSQL = 'AND items_fts MATCH ?2 ';
  LibraryPrefixFilterSQL = 'AND i.normalized_title>=?2 AND i.normalized_title<?2||char(1114111) ';
  LibraryEmptySearchSQL = 'AND ?2='''' ';
  LibraryOrderTitleSQL = 'ORDER BY i.normalized_title,i.row_id ';
  LibraryOrderRankSQL = 'ORDER BY bm25(items_fts),i.row_id ';
  LibraryOrderAddedSQL = 'ORDER BY i.added_utc DESC,i.row_id ';
  LibraryOrderHistorySQL = 'ORDER BY u.last_played DESC,i.row_id ';
  LibraryCompleteSnapshotSQL = 'UPDATE items SET missing=1 WHERE source_key=?1 AND (?2='''' OR kind=?2) AND seen_token<>?3';
  LibraryStateSelectSQL = 'SELECT item_key,favorite,watchlist,watched,position_ms,duration_ms,last_played FROM user_state WHERE profile_id=?1 AND item_key=?2';
  LibraryReadPageSQL = ',i.row_id FROM items i LEFT JOIN user_state u ON 0 WHERE i.source_key=?1 AND i.row_id>?2 ORDER BY i.row_id LIMIT ?3';
  LibraryNextEpisodeSQL =
    'FROM items i LEFT JOIN user_state u ON u.item_key=i.item_key AND u.profile_id=?1 ' +
    'WHERE i.series_key=?2 AND i.kind=''Episode'' AND i.missing=0 AND COALESCE(u.watched,0)=0 ' +
    'AND (i.season>?3 OR (i.season=?3 AND i.episode>?4)) ORDER BY i.season,i.episode,i.row_id LIMIT 1';
  LibraryMetadataWriteSQL = 'INSERT INTO metadata_overrides(item_key,kind,tmdb_id,updated_utc) VALUES(?1,?2,?3,?4) ON CONFLICT(item_key) DO UPDATE SET kind=excluded.kind,tmdb_id=excluded.tmdb_id,updated_utc=excluded.updated_utc';
  LibraryMetadataReadSQL = 'SELECT tmdb_id FROM metadata_overrides WHERE item_key=?1 AND kind=?2';
  LibraryFindItemSQL = 'FROM items i LEFT JOIN user_state u ON u.item_key=i.item_key AND u.profile_id=?1 WHERE i.source_key=?2 AND i.item_key=?3 AND i.missing=0 LIMIT 1';
  LibraryFTSInsertSQL = 'INSERT INTO items_fts(rowid,item_key,normalized_title,normalized_group) VALUES(?1,?2,?3,?4)';
  LibraryFTSDeleteSQL = 'DELETE FROM items_fts WHERE rowid=?1';
  LibraryApplyStateSQL =
    'UPDATE user_state SET favorite=CASE WHEN ?3 THEN ?4 ELSE favorite END,' +
    'watchlist=CASE WHEN ?5 THEN ?6 ELSE watchlist END,' +
    'position_ms=CASE WHEN ?7 AND ?8 THEN 0 WHEN ?9 THEN ?10 ELSE position_ms END,' +
    'duration_ms=CASE WHEN ?9 THEN ?11 ELSE duration_ms END,' +
    'last_played=CASE WHEN ?9 THEN ?12 ELSE last_played END,' +
    'watched=CASE WHEN ?7 THEN ?8 WHEN ?9 THEN ?13 ELSE watched END WHERE profile_id=?1 AND item_key=?2';
  LibraryRecoveryReceiptReadSQL = 'SELECT value FROM library_meta WHERE key=''state_journal_receipt''';
  LibraryRecordViewSQL =
    'INSERT INTO user_state(profile_id,item_key,last_played) SELECT ?1,?2,?3 ' +
    'WHERE EXISTS(SELECT 1 FROM items WHERE item_key=?2 AND missing=0) ' +
    'ON CONFLICT(profile_id,item_key) DO UPDATE SET last_played=MAX(user_state.last_played,excluded.last_played)';
  LibraryRecoveryReceiptWriteSQL = 'INSERT INTO library_meta(key,value) VALUES(''state_journal_receipt'',?1) ON CONFLICT(key) DO UPDATE SET value=excluded.value';

var
  CapabilityLock: TCriticalSection;
  RuntimeFTS5: Integer = -1;

function RuntimeHasFTS5(Connection: TSQLiteConnection): Boolean;
begin
  CapabilityLock.Enter;
  try
    if RuntimeFTS5 < 0 then
      try
        Connection.Exec('CREATE VIRTUAL TABLE temp.iptv_fts_probe USING fts5(value); DROP TABLE temp.iptv_fts_probe;');
        RuntimeFTS5 := 1;
      except
        on E: ESQLiteError do
        begin
          if (E.Code and $FF) <> 1 then raise;
          RuntimeFTS5 := 0;
        end;
      end;
    Result := RuntimeFTS5 = 1;
  finally CapabilityLock.Leave; end;
end;

var LibraryPathResolved: string; LibraryPathLock: TCriticalSection;

function LibraryDatabasePath: string;
begin
  var QA := GetEnvironmentVariable('VLC_IPTV_QA_CACHE_ROOT');
  if QA <> '' then
  begin
    if not TPath.IsPathRooted(QA) or (GetEnvironmentVariable('VLC_SETTINGS_TEST_ID') = '') then
      raise EArgumentException.Create('Isolated absolute QA database directory required');
    Exit(TPath.Combine(QA, 'iptv-library-v2.sqlite3'));
  end;
  Result := ExpandFileName(PlayerDataPath('library\iptv-library-v2.sqlite3'));
  if LibraryPathResolved <> '' then Exit(LibraryPathResolved);
  // One-time move of the library and its side files from beside the
  // executable into the library folder. If another running copy still holds
  // the old file, keep using it for this process.
  LibraryPathLock.Enter;
  try
    if LibraryPathResolved <> '' then Exit(LibraryPathResolved);
    var Legacy := ExpandFileName(PlayerDataPath('iptv-library-v2.sqlite3'));
    if not TFile.Exists(Result) and TFile.Exists(Legacy) then
    try
      TDirectory.CreateDirectory(ExtractFileDir(Result));
      TFile.Move(Legacy, Result);
      for var Suffix in ['-wal', '-shm', '.pending-state'] do
        if TFile.Exists(Legacy + Suffix) then
          try TFile.Move(Legacy + Suffix, Result + Suffix); except end;
    except
      Result := Legacy;
    end;
    if not SameText(Result, Legacy) then
      for var Stale in [Legacy + '.state-writer.lock',
        ExpandFileName(PlayerDataPath('iptv-library-session.lock'))] do
        try if TFile.Exists(Stale) and (TFile.GetSize(Stale) = 0) then TFile.Delete(Stale); except end;
    LibraryPathResolved := Result;
  finally
    LibraryPathLock.Leave;
  end;
end;

function ValidLibraryKey(const Value: string): Boolean;
begin
  Result := False;
  if Length(Value) <> 64 then Exit;
  for var C in Value do
    if not CharInSet(C, ['0'..'9', 'a'..'f', 'A'..'F']) then Exit;
  Result := True;
end;

function ValidProfile(const Value: string): Boolean;
begin
  Result := (Value = 'default') or TRegEx.IsMatch(Value, '^[0-9a-f]{32}$');
end;

function NormalizeLibraryText(const Value: string): string;
var Builder: TStringBuilder; Space: Boolean;
begin
  Builder := TStringBuilder.Create;
  try
    Space := True;
    for var Character in Value.ToLowerInvariant do
    begin
      var C := Character;
      // Search normalization only. Display title and source identity are retained.
      if (C = #$0640) or ((Ord(C) >= $064B) and (Ord(C) <= $065F)) or
         ((Ord(C) >= $0610) and (Ord(C) <= $061A)) or (C = #$0670) then Continue;
      case C of
        #$0622, #$0623, #$0625, #$0671: C := #$0627;
        #$0649: C := #$064A;
      end;
      if TCharacter.IsLetterOrDigit(C) then
      begin Builder.Append(C); Space := False; end
      else if not Space then
      begin Builder.Append(' '); Space := True; end;
      if Builder.Length >= 2048 then Break;
    end;
    Result := Trim(Builder.ToString);
  finally Builder.Free; end;
end;

function CanonicalContentKey(const Entry: TLibraryEntry; out Confidence: Integer): string;
begin
  Confidence := 0;
  if (Entry.CanonicalKey <> '') and (Entry.IdentityConfidence >= 3) and
     TRegEx.IsMatch(Entry.CanonicalKey, '^manual:[0-9a-f]{64}$') then
  begin Confidence := 3; Exit(Entry.CanonicalKey); end;
  if (Entry.TMDBID > 0) and ((Entry.Kind = 'Movies / VOD') or (Entry.Kind = 'Series') or (Entry.Kind = 'Episode')) then
  begin
    Confidence := 2;
    Result := 'tmdb:' + Entry.Kind + ':' + IntToStr(Entry.TMDBID);
    if Entry.Kind = 'Episode' then
    begin
      if (Entry.SeasonNumber < 0) or (Entry.EpisodeNumber < 0) then begin Confidence := 0; Exit(''); end;
      Result := Result + ':' + IntToStr(Entry.SeasonNumber) + ':' + IntToStr(Entry.EpisodeNumber);
    end;
    Exit;
  end;
  // The provider explicitly declares this EPG/channel identifier. Keep its
  // case and source scope: equal names or IDs from unrelated providers never
  // establish a cross-account alternative. Length 512 may be an old truncated
  // card value and is deliberately not accepted as an exact identity.
  var GuideID:=Entry.TvgID;
  var GuidePrefix:='source-epg:'+Entry.SourceKey+':';
  if (GuideID='') and (Entry.IdentityConfidence=2) and Entry.CanonicalKey.StartsWith(GuidePrefix) then
    GuideID:=Copy(Entry.CanonicalKey,Length(GuidePrefix)+1,MaxInt);
  if (Entry.Kind='Live TV') and ValidLibraryKey(Entry.SourceKey) and
    (Length(GuideID)>0) and (Length(GuideID)<512) and
    not TRegEx.IsMatch(GuideID,'[\x00-\x1f\x7f]') then
  begin
    Confidence:=2;Exit(GuidePrefix+GuideID);
  end;
  // Normalized text is a suggestion, never permission to auto-switch playback.
  var Text := NormalizeLibraryText(Entry.Title);
  if Text = '' then Exit('');
  Confidence := 1;
  Result := 'title:' + THashSHA2.GetHashString(Entry.Kind + #0 + Text + #0 + IntToStr(Entry.Year));
end;

function FTSQuery(const Search: string): string;
begin
  Result := '';
  var Count := 0;
  for var Token in NormalizeLibraryText(Copy(Search, 1, 256)).Split([' '], TStringSplitOptions.ExcludeEmpty) do
  begin
    if Result <> '' then Result := Result + ' AND ';
    Result := Result + '"' + Token.Replace('"', '""') + '"*';
    Inc(Count);
    if Count = 8 then Break;
  end;
end;

function KindAllowed(const Value: string): Boolean;
begin
  Result := (Value = 'Live TV') or (Value = 'Movies / VOD') or (Value = 'Series') or (Value = 'Episode');
end;

function ValidArtworkReference(const Value: string): Boolean;
begin
  Result := Value.StartsWith('https://', True) or Value.StartsWith('http://', True) or
    TRegEx.IsMatch(Value, '^artwork-disk://[0-9a-fA-F]{64}$');
end;

function ArtworkDocument(const Entry: TLibraryEntry): string;
begin
  Result := '';
  var URLs := TStringList.Create;
  var Root := TJSONObject.Create;
  try
    var Candidates := TArray<string>.Create(Entry.Artwork) + Copy(Entry.ArtworkCandidates, 0, 16);
    var URLBytes := 0;
    for var Candidate in Candidates do
    begin
      var URL := Trim(Candidate);
      if (URL = '') or (Length(URL) > 8192) or (URLs.Count >= 5) then Continue;
      if not ValidArtworkReference(URL) then Continue;
      var Valid := True;
      for var C in URL do if (Ord(C) < 32) or (Ord(C) = 127) then begin Valid := False; Break; end;
      var Bytes := TEncoding.UTF8.GetByteCount(URL);
      if Valid and (URLs.IndexOf(URL) < 0) and (URLBytes + Bytes <= 24 * 1024) then
      begin URLs.Add(URL); Inc(URLBytes, Bytes); end;
    end;
    var HasExtra := (Entry.Capabilities.ArchiveDays > 0) or (Entry.Capabilities.ChannelNumber > 0) or
      (Entry.Capabilities.CatchupMode <> '') or (Entry.Capabilities.CatchupTemplate <> '') or
      (Length(Entry.PlaybackOptions) > 0);
    if (URLs.Count = 0) and not HasExtra then Exit;
    Root.AddPair('source', Entry.SourceKey); Root.AddPair('item', Entry.ItemKey);
    var Items := TJSONArray.Create; Root.AddPair('urls', Items);
    for var URL in URLs do Items.Add(URL);
    Root.AddPair('archive', TJSONNumber.Create(EnsureRange(Entry.Capabilities.ArchiveDays, 0, 365)));
    Root.AddPair('number', TJSONNumber.Create(Max(0, Entry.Capabilities.ChannelNumber)));
    Root.AddPair('catchup', Copy(Entry.Capabilities.CatchupMode, 1, 64));
    Root.AddPair('template', Copy(Entry.Capabilities.CatchupTemplate, 1, 8192));
    var Options := TJSONArray.Create; Root.AddPair('options', Options);
    var HasAgent := False; var HasReferrer := False;
    for var Option in Entry.PlaybackOptions do
    begin
      if Length(Option) > 2048 then Continue;
      var Valid := True;
      for var C in Option do if (Ord(C) < 32) or (Ord(C) = 127) then begin Valid := False; Break; end;
      if not Valid then Continue;
      if Option.StartsWith(':http-user-agent=', True) and not HasAgent then
      begin Options.Add(Option); HasAgent := True; end
      else if Option.StartsWith(':http-referrer=', True) and not HasReferrer then
      begin Options.Add(Option); HasReferrer := True; end;
    end;
    Result := Root.ToJSON;
    // Drop secondary poster candidates before rejecting unusually large card
    // metadata; never truncate an authenticated catchup URL into another URL.
    while (TEncoding.UTF8.GetByteCount(Result) > 48 * 1024) and (Items.Count > 1) do
    begin Items.Remove(Items.Count - 1).Free; Result := Root.ToJSON; end;
  finally Root.Free; URLs.Free; end;
end;

function SealArtwork(const Document: string): string;
begin
  Result := '';
  if Document = '' then Exit;
  var Clear := TEncoding.UTF8.GetBytes(Document);
  if Length(Clear) > 48 * 1024 then raise EArgumentException.Create('Artwork references exceed bounds');
  var Sealed := ProtectIPTVData(Clear, True, 64 * 1024);
  if Length(Sealed) = 0 then raise EConvertError.Create('Artwork reference protection failed');
  Result := TNetEncoding.Base64.EncodeBytesToString(Sealed);
end;

procedure ReadArtwork(const Payload: string; var Entry: TLibraryEntry);
begin
  if (Payload = '') or (Length(Payload) > 88 * 1024) then Exit;
  // One corrupt/missing-account artwork record leaves a placeholder card. It
  // must not prevent reading unrelated titles or bypass playback verification.
  try
    var Clear := ProtectIPTVData(TNetEncoding.Base64.DecodeStringToBytes(Payload), False, 64 * 1024);
    if (Length(Clear) = 0) or (Length(Clear) > 48 * 1024) then Exit;
    var Root := TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Clear));
    try
      if not (Root is TJSONObject) or (Root.GetValue<string>('source', '') <> Entry.SourceKey) or
        (Root.GetValue<string>('item', '') <> Entry.ItemKey) then Exit;
      var URLs := Root.FindValue('urls');
      if not (URLs is TJSONArray) or (TJSONArray(URLs).Count > 5) then Exit;
      SetLength(Entry.ArtworkCandidates, TJSONArray(URLs).Count);
      for var I := 0 to High(Entry.ArtworkCandidates) do
      begin
        var URL := TJSONArray(URLs).Items[I].Value;
        if (Length(URL) > 8192) or not ValidArtworkReference(URL) then
        begin Entry.ArtworkCandidates := nil; Exit; end;
        Entry.ArtworkCandidates[I] := URL;
      end;
      if Length(Entry.ArtworkCandidates) > 0 then Entry.Artwork := Entry.ArtworkCandidates[0];
      Entry.Capabilities.ArchiveDays := EnsureRange(Root.GetValue<Integer>('archive', 0), 0, 365);
      Entry.Capabilities.ChannelNumber := Max(0, Root.GetValue<Integer>('number', 0));
      Entry.Capabilities.CatchupMode := Copy(Root.GetValue<string>('catchup', ''), 1, 64);
      Entry.Capabilities.CatchupTemplate := Copy(Root.GetValue<string>('template', ''), 1, 8192);
      var Options := Root.FindValue('options');
      if Options is TJSONArray then
      begin
        if TJSONArray(Options).Count > 16 then Exit;
        SetLength(Entry.PlaybackOptions, TJSONArray(Options).Count);
        for var I := 0 to High(Entry.PlaybackOptions) do
        begin
          var Option := TJSONArray(Options).Items[I].Value;
          if (Length(Option) > 2048) or not (Option.StartsWith(':http-user-agent=', True) or
            Option.StartsWith(':http-referrer=', True)) then begin Entry.PlaybackOptions := nil; Exit; end;
          Entry.PlaybackOptions[I] := Option;
        end;
      end;
    finally Root.Free; end;
  except
    on E: Exception do begin Entry.Artwork := ''; Entry.ArtworkCandidates := nil; end;
  end;
end;

constructor TLibraryDatabase.Create(const Cancel: TFunc<Boolean>; const FileName: string);
begin
  inherited Create;
  var Path := FileName;
  if Path = '' then Path := LibraryDatabasePath;
  FConnection := TSQLiteConnection.Create(Path, Cancel, False, False);
  InitializeSchema;
end;

destructor TLibraryDatabase.Destroy;
begin
  FConnection.Free;
  inherited;
end;

procedure TLibraryDatabase.InitializeSchema;
begin
  var Version := FConnection.ScalarInt64('PRAGMA user_version');
  var ApplicationID := FConnection.ScalarInt64('PRAGMA application_id');
  if (Version < 0) or (Version > LibrarySchemaVersion) then
    raise ESQLiteError.CreateCode(21, 'unsupported library schema');
  if ((Version > 0) and (ApplicationID <> LibraryApplicationID)) or
     ((Version = 0) and (ApplicationID <> 0)) then
    raise ESQLiteError.CreateCode(21, 'foreign library application');
  if (Version = 0) and
     (FConnection.ScalarInt64('SELECT COUNT(*) FROM sqlite_master WHERE name NOT LIKE ''sqlite_%''') <> 0) then
    raise ESQLiteError.CreateCode(21, 'unknown existing database schema');
  // Do not change an unrelated/newer database's journal mode before rejecting it.
  FConnection.ConfigureStorage;
  if Version < LibrarySchemaVersion then
  begin
    // Index migration may touch a large existing catalog. Callers initialize
    // the optional library on a worker; this is never a card-render operation.
    FConnection.SetTimeLimitMS(120000);
    FConnection.BeginWrite;
    try
      // Another first-use connection may have initialized while BEGIN waited.
      Version := FConnection.ScalarInt64('PRAGMA user_version');
      if Version = 0 then
      begin
      if FConnection.ScalarInt64('SELECT COUNT(*) FROM sqlite_master WHERE name NOT LIKE ''sqlite_%''') <> 0 then
        raise ESQLiteError.CreateCode(21, 'unknown existing database schema');
      FConnection.Exec(LibrarySchemaSQL);
      FConnection.Exec('PRAGMA application_id=1229997142');
      Version := 1;
      end
      else if (Version > LibrarySchemaVersion) or
        (FConnection.ScalarInt64('PRAGMA application_id') <> LibraryApplicationID) then
        raise ESQLiteError.CreateCode(21, 'concurrent unsupported schema');
      if Version = 1 then
      begin
        FConnection.Exec(LibraryMigration2SQL);
        FConnection.Exec('PRAGMA user_version=2');
      end;
      FConnection.Commit;
    except FConnection.Rollback; raise; end;
  end;
  if GetMeta('source-epg-identities-v1')<>'1' then
  begin
    FConnection.SetTimeLimitMS(120000);FConnection.BeginWrite;
    try
      if GetMeta('source-epg-identities-v1')<>'1' then
      begin
        FConnection.Exec(LibraryLiveIdentityUpgradeSQL);
        SetMeta('source-epg-identities-v1','1');
      end;
      FConnection.Commit;
    except FConnection.Rollback;raise;end;
  end;
  if GetMeta('channel-group-cache-v1')<>'1' then
  begin
    FConnection.BeginWrite;
    try
      FConnection.Exec(LibraryGroupCacheSchemaSQL);SetMeta('channel-group-cache-v1','1');
      if GetMeta('channel-group-revision')='' then SetMeta('channel-group-revision',TGUID.NewGuid.ToString);
      FConnection.Commit;
    except FConnection.Rollback;raise;end;
  end;
  FConnection.SetTimeLimitMS(15000);
  var FTS := GetMeta('fts5');
  if not RuntimeHasFTS5(FConnection) then
  begin
    FHasFTS := False;
    if FTS = '' then SetMeta('fts5', '0');
    Exit;
  end;
  if FTS = '' then
  begin
    // Capability was probed on a temporary table above. A failure here is a
    // real schema/storage error, not permission to silently hide corruption.
    FConnection.Exec(LibraryFTSSQL);
    FHasFTS := True;
    SetMeta('fts5', '1');
  end
  else FHasFTS := (FTS = '1') and (GetMeta('fts_dirty') <> '1');
  FConnection.SetTimeLimitMS(15000);
end;

function TLibraryDatabase.GetMeta(const Key: string): string;
begin
  var Query := FConnection.Prepare('SELECT value FROM library_meta WHERE key=?1');
  try
    Query.BindText(1, Key);
    Result := '';
    if Query.Step then Result := Query.ColumnText(0);
  finally Query.Free; end;
end;

procedure TLibraryDatabase.SetMeta(const Key, Value: string);
begin
  if (Length(Key) > 256) or (Length(Value) > 4096) then raise EArgumentException.Create('Library metadata exceeds bounds');
  var Query := FConnection.Prepare('INSERT INTO library_meta(key,value) VALUES(?1,?2) ON CONFLICT(key) DO UPDATE SET value=excluded.value');
  try Query.BindText(1, Key); Query.BindText(2, Value); Query.Execute; finally Query.Free; end;
end;

function TLibraryDatabase.BeginSnapshot(const Scope, Kind: string): string;
begin
  if not ValidLibraryKey(Scope) or ((Kind <> '') and not KindAllowed(Kind)) then
    raise EArgumentException.Create('Invalid snapshot scope');
  Result := TGUID.NewGuid.ToString.Replace('{', '').Replace('}', '').Replace('-', '').ToLowerInvariant;
  FConnection.BeginWrite;
  try
    var Query := FConnection.Prepare('INSERT OR IGNORE INTO sources(source_key) VALUES(?1)');
    try Query.BindText(1, Scope); Query.Execute; finally Query.Free; end;
    Query := FConnection.Prepare('UPDATE sources SET complete=0 WHERE source_key=?1');
    try Query.BindText(1, Scope); Query.Execute; finally Query.Free; end;
    Query := FConnection.Prepare('INSERT INTO source_sections(source_key,kind,complete,last_sync) VALUES(?1,?2,0,0) ON CONFLICT(source_key,kind) DO UPDATE SET complete=0');
    try Query.BindText(1, Scope); Query.BindText(2, Kind); Query.Execute; finally Query.Free; end;
    Query := FConnection.Prepare('UPDATE source_sections SET complete=0 WHERE source_key=?1 AND (?2='''' OR kind=?2 OR kind='''')');
    try Query.BindText(1, Scope); Query.BindText(2, Kind); Query.Execute; finally Query.Free; end;
    // Expired runs can be retried. Recent concurrent runs must finish or cancel first.
    Query := FConnection.Prepare('DELETE FROM sync_runs WHERE source_key=?1 AND started_utc<?2');
    try Query.BindText(1, Scope); Query.BindInt64(2, DateTimeToUnix(Now, False) - 3600); Query.Execute; finally Query.Free; end;
    Query := FConnection.Prepare('SELECT 1 FROM sync_runs WHERE source_key=?1 AND (kind=?2 OR kind='''' OR ?2='''') LIMIT 1');
    try
      Query.BindText(1, Scope); Query.BindText(2, Kind);
      if Query.Step then raise ESQLiteError.CreateCode(5, 'concurrent catalog snapshot');
    finally Query.Free; end;
    Query := FConnection.Prepare('INSERT INTO sync_runs(token,source_key,kind,started_utc) VALUES(?1,?2,?3,?4)');
    try
      Query.BindText(1, Result); Query.BindText(2, Scope); Query.BindText(3, Kind);
      Query.BindInt64(4, DateTimeToUnix(Now, False)); Query.Execute;
    finally Query.Free; end;
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

procedure TLibraryDatabase.RetirePreviousState(const ItemKey, OldCanonical, OldTitle: string);
begin
  if not FConnection.InTransaction then raise ESQLiteError.CreateCode(21, 'identity retirement transaction');
  var ID := TGUID.NewGuid.ToString;
  var Query := FConnection.Prepare(LibraryRetireStateSQL);
  try
    Query.BindText(1, ID); Query.BindText(2, ItemKey); Query.BindText(3, OldCanonical);
    Query.BindText(4, OldTitle); Query.BindInt64(5, DateTimeToUnix(Now, False)); Query.Execute;
  finally Query.Free; end;
  Query := FConnection.Prepare(LibraryRetireBookmarksSQL);
  try Query.BindText(1, ID); Query.BindText(2, ItemKey); Query.Execute; finally Query.Free; end;
  Query := FConnection.Prepare(LibraryRetireTracksSQL);
  try Query.BindText(1, ID); Query.BindText(2, ItemKey); Query.Execute; finally Query.Free; end;
  Query := FConnection.Prepare('INSERT INTO retired_legacy_history SELECT ?1,profile_id,item_key,ordinal,?3,?4,?5 FROM library_legacy_history WHERE item_key=?2');
  try
    Query.BindText(1, ID); Query.BindText(2, ItemKey); Query.BindText(3, OldCanonical);
    Query.BindText(4, OldTitle); Query.BindInt64(5, DateTimeToUnix(Now, False)); Query.Execute;
  finally Query.Free; end;
  SetMeta('legacy_recent_block:' + ItemKey, 'retired-identity');
  for var TableName in ['user_state', 'bookmarks', 'track_preferences', 'library_legacy_history'] do
  begin
    Query := FConnection.Prepare('DELETE FROM ' + TableName + ' WHERE item_key=?1');
    try Query.BindText(1, ItemKey); Query.Execute; finally Query.Free; end;
  end;
end;

procedure TLibraryDatabase.SaveBatch(const Scope: string; const Entries: TArray<TLibraryEntry>;
  const Snapshot: string; OnlyNew: Boolean);
begin
  if not ValidLibraryKey(Scope) or (Length(Entries) > 2048) then
    raise EArgumentException.Create('Invalid catalog batch');
  FConnection.SetTimeLimitMS(15000);
  FConnection.BeginWrite;
  try
    var Kind := '';
    if Snapshot <> '' then
    begin
      var Run := FConnection.Prepare('SELECT kind FROM sync_runs WHERE token=?1 AND source_key=?2');
      try
        Run.BindText(1, Snapshot); Run.BindText(2, Scope);
        if not Run.Step then raise EArgumentException.Create('Unknown catalog snapshot');
        Kind := Run.ColumnText(0);
      finally Run.Free; end;
    end;
    if not FHasFTS and (GetMeta('fts5') = '1') then SetMeta('fts_dirty', '1');
    var InsertSource := FConnection.Prepare('INSERT OR IGNORE INTO sources(source_key) VALUES(?1)');
    try InsertSource.BindText(1, Scope); InsertSource.Execute; finally InsertSource.Free; end;
    var ActiveKinds := TDictionary<string, Boolean>.Create;
    try
    if Snapshot = '' then
    begin
      var Runs := FConnection.Prepare('SELECT kind FROM sync_runs WHERE source_key=?1 AND started_utc>=?2');
      try
        Runs.BindText(1, Scope); Runs.BindInt64(2, DateTimeToUnix(Now, False) - 3600);
        while Runs.Step do ActiveKinds.AddOrSetValue(Runs.ColumnText(0), True);
      finally Runs.Free; end;
      var Incomplete := FConnection.Prepare('UPDATE sources SET complete=0 WHERE source_key=?1');
      try Incomplete.BindText(1, Scope); Incomplete.Execute; finally Incomplete.Free; end;
    end;
    var Insert := FConnection.Prepare(LibraryUpsertSQL);
    var Find := FConnection.Prepare('SELECT row_id,normalized_title,normalized_group,source_key,canonical_key,confidence,title,provider_tmdb_id,kind,season,episode,category_key,missing,group_text,artwork_digest FROM items WHERE item_key=?1');
    var OverrideQuery := FConnection.Prepare(LibraryMetadataReadSQL);
    var CardWrite := FConnection.Prepare(LibraryCardWriteSQL);
    var CountAdd := FConnection.Prepare(LibraryCategoryDeltaSQL);
    var CountRemove := FConnection.Prepare(LibraryCategoryRemoveSQL);
    var InvalidateSection := FConnection.Prepare('UPDATE source_sections SET complete=0 WHERE source_key=?1 AND (kind=?2 OR kind='''')');
    var FTSInsert, FTSDelete: TSQLiteStatement;
    FTSInsert := nil; FTSDelete := nil;
    try
      if FHasFTS then
      begin FTSInsert := FConnection.Prepare(LibraryFTSInsertSQL); FTSDelete := FConnection.Prepare(LibraryFTSDeleteSQL); end;
      for var Entry in Entries do
      begin
        FConnection.CheckCancelled;
        if ActiveKinds.ContainsKey('') or ActiveKinds.ContainsKey(Entry.Kind) then
          raise ESQLiteError.CreateCode(5, 'partial write during complete catalog snapshot');
        if (Entry.SourceKey <> Scope) or not ValidLibraryKey(Entry.ItemKey) or
           not KindAllowed(Entry.Kind) or ((Kind <> '') and (Entry.Kind <> Kind)) or
           (Trim(Entry.Title) = '') then
          raise EArgumentException.Create('Invalid catalog identity or kind');
        if (Length(Entry.ProviderID) > 8192) or (Length(Entry.CategoryKey) > 2048) or
           (Length(Entry.Title) > 4096) or (Length(Entry.Group) > 2048) then
          raise EArgumentException.Create('Catalog field exceeds bounds');
        // Playback locators belong in the existing encrypted source/locator
        // cache, never this searchable plaintext metadata database.
        var IdentityText := Entry.ProviderID.ToLowerInvariant;
        if (Pos('://', IdentityText) > 0) or (Pos('username=', IdentityText) > 0) or
           (Pos('password=', IdentityText) > 0) or (Pos('token=', IdentityText) > 0) or
           (Pos('authorization=', IdentityText) > 0) then
          raise EArgumentException.Create('Playback locator is not a catalog provider identity');
        if (Entry.SeriesKey <> '') and not ValidLibraryKey(Entry.SeriesKey) then
          raise EArgumentException.Create('Invalid series identity');
        var NormalTitle := NormalizeLibraryText(Entry.Title);
        var NormalGroup := NormalizeLibraryText(Entry.Group);
        var FTSChanged := True;
        var EffectiveEntry := Entry;
        OverrideQuery.BindText(1, Entry.ItemKey); OverrideQuery.BindText(2, Entry.Kind);
        if OverrideQuery.Step then EffectiveEntry.TMDBID := OverrideQuery.ColumnInt64(0);
        OverrideQuery.Reset;
        var Confidence: Integer;
        var Canonical := CanonicalContentKey(EffectiveEntry, Confidence);
        var WasPresent := False;
        var OldKind := ''; var OldCategory := ''; var OldArtworkDigest := '';
        Find.BindText(1, Entry.ItemKey);
        if Find.Step then
        begin
          if Find.ColumnText(3) <> Scope then raise EArgumentException.Create('Cross-source item identity rejected');
          // Legacy snapshots are older than authoritative SQLite metadata. The
          // writer transaction makes this check-and-insert race-free.
          if OnlyNew then begin Find.Reset; Continue; end;
          WasPresent := Find.ColumnInt64(12) = 0;
          OldKind := Find.ColumnText(8); OldCategory := Find.ColumnText(11);
          OldArtworkDigest := Find.ColumnText(14);
          FTSChanged := (Find.ColumnText(1) <> NormalTitle) or (Find.ColumnText(2) <> NormalGroup);
          // Only an authoritative change may detach state. Renaming, language
          // labels, quality tags and newly acquired TMDB metadata are not proof.
          if (Entry.TMDBID > 0) and (Find.ColumnInt64(7) > 0) and
             ((Entry.TMDBID <> Find.ColumnInt64(7)) or (Entry.Kind <> Find.ColumnText(8)) or
              ((Entry.Kind = 'Episode') and ((Entry.SeasonNumber <> Find.ColumnInt64(9)) or
               (Entry.EpisodeNumber <> Find.ColumnInt64(10))))) then
          begin
            RetirePreviousState(Entry.ItemKey, Find.ColumnText(4), Find.ColumnText(6));
            // The correction belonged to the retired movie, not a reused ID.
            var RemoveOverride := FConnection.Prepare('DELETE FROM metadata_overrides WHERE item_key=?1');
            try RemoveOverride.BindText(1, Entry.ItemKey); RemoveOverride.Execute; finally RemoveOverride.Free; end;
            EffectiveEntry := Entry; Canonical := CanonicalContentKey(EffectiveEntry, Confidence);
            var ClearCard := FConnection.Prepare('UPDATE items SET artwork_payload='''',artwork_digest='''',tvg_id='''',rating_milli=0,synopsis='''',rating_source='''',container_extension='''' WHERE item_key=?1');
            try ClearCard.BindText(1, Entry.ItemKey); ClearCard.Execute; finally ClearCard.Free; end;
            OldArtworkDigest := '';
          end;
        end;
        Find.Reset;
        var Added := Entry.AddedUTC;
        if (Added < 0) or (Added > DateTimeToUnix(Now, False) + 86400) then Added := 0;
        Insert.BindText(1, Scope); Insert.BindText(2, Entry.ItemKey);
        Insert.BindText(3, Entry.ProviderID); Insert.BindText(4, Entry.CategoryKey);
        Insert.BindText(5, Entry.Kind); Insert.BindText(6, Entry.Title);
        Insert.BindText(7, NormalTitle); Insert.BindText(8, Entry.Group); Insert.BindText(9, NormalGroup);
        Insert.BindInt64(10, Added); Insert.BindInt64(11, Ord(Entry.Radio));
        Insert.BindText(12, Canonical); Insert.BindInt64(13, Confidence);
        Insert.BindText(14, Entry.SeriesKey); Insert.BindInt64(15, Entry.SeasonNumber);
        Insert.BindInt64(16, Entry.EpisodeNumber); Insert.BindInt64(17, Max(0, EffectiveEntry.TMDBID));
        Insert.BindInt64(18, EnsureRange(Entry.Year, 0, 9999)); Insert.BindText(19, Snapshot);
        Insert.BindInt64(20, Max(0, Entry.TMDBID));
        Insert.Execute; Insert.Reset;
        if Snapshot = '' then
        begin
          InvalidateSection.BindText(1, Scope); InvalidateSection.BindText(2, Entry.Kind);
          InvalidateSection.Execute; InvalidateSection.Reset;
          if (OldKind <> '') and (OldKind <> Entry.Kind) then
          begin
            InvalidateSection.BindText(1, Scope); InvalidateSection.BindText(2, OldKind);
            InvalidateSection.Execute; InvalidateSection.Reset;
          end;
        end;
        var SameCategory := WasPresent and (OldKind = Entry.Kind) and (OldCategory = Entry.CategoryKey);
        if WasPresent and not SameCategory then
        begin
          CountRemove.BindText(1, Scope); CountRemove.BindText(2, OldKind);
          CountRemove.BindText(3, OldCategory); CountRemove.Execute; CountRemove.Reset;
        end;
        CountAdd.BindText(1, Scope); CountAdd.BindText(2, Entry.Kind); CountAdd.BindText(3, Entry.CategoryKey);
        CountAdd.BindText(4, Entry.Group); CountAdd.BindInt64(5, Ord(not SameCategory));
        CountAdd.Execute; CountAdd.Reset;
        var Artwork := ArtworkDocument(Entry); var ArtworkDigest := ''; var ArtworkPayload := '';
        if Artwork <> '' then
        begin
          ArtworkDigest := THashSHA2.GetHashString(Artwork);
          if ArtworkDigest <> OldArtworkDigest then ArtworkPayload := SealArtwork(Artwork);
        end;
        var Rating: Int64 := 0;
        if not IsNan(Entry.Rating) and not IsInfinite(Entry.Rating) then
          Rating := Round(EnsureRange(Entry.Rating, 0.0, 10.0) * 1000);
        CardWrite.BindText(1, Entry.ItemKey); CardWrite.BindText(2, ArtworkPayload);
        CardWrite.BindText(3, ArtworkDigest); CardWrite.BindText(4, Copy(Entry.TvgID, 1, 512));
        CardWrite.BindInt64(5, Rating); CardWrite.BindInt64(6, EnsureRange(Entry.QualityRank, 1, 5));
        CardWrite.BindText(7, Copy(Entry.Synopsis, 1, 4096)); CardWrite.BindText(8, Copy(Entry.RatingSource, 1, 128));
        CardWrite.BindText(9, Copy(Entry.ContainerExtension, 1, 32)); CardWrite.Execute; CardWrite.Reset;
        if FHasFTS and FTSChanged then
        begin
          Find.BindText(1, Entry.ItemKey);
          if Find.Step then
          begin
            var RowID := Find.ColumnInt64(0);
            FTSDelete.BindInt64(1, RowID); FTSDelete.Execute; FTSDelete.Reset;
            FTSInsert.BindInt64(1, RowID); FTSInsert.BindText(2, Entry.ItemKey);
            FTSInsert.BindText(3, NormalTitle); FTSInsert.BindText(4, NormalGroup);
            FTSInsert.Execute; FTSInsert.Reset;
          end;
          Find.Reset;
        end;
      end;
    finally
      InvalidateSection.Free; CountRemove.Free; CountAdd.Free; CardWrite.Free;
      FTSDelete.Free; FTSInsert.Free; OverrideQuery.Free; Find.Free; Insert.Free;
    end;
    finally ActiveKinds.Free; end;
    SetMeta('channel-group-revision',TGUID.NewGuid.ToString);
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

procedure TLibraryDatabase.FinishSnapshot(const Scope, Kind, Snapshot: string; Successful: Boolean;
  const IncompleteKinds: TArray<string>);
begin
  for var PartialKind in IncompleteKinds do
    if not KindAllowed(PartialKind) then raise EArgumentException.Create('Invalid incomplete catalog section');
  FConnection.BeginWrite;
  try
    var Run := FConnection.Prepare('SELECT 1 FROM sync_runs WHERE token=?1 AND source_key=?2 AND kind=?3');
    try
      Run.BindText(1, Snapshot); Run.BindText(2, Scope); Run.BindText(3, Kind);
      if not Run.Step then raise EArgumentException.Create('Snapshot ownership mismatch');
    finally Run.Free; end;
    if Successful then
    begin
      FConnection.SetTimeLimitMS(120000);
      var Query := FConnection.Prepare(LibraryCompleteSnapshotSQL);
      try Query.BindText(1, Scope); Query.BindText(2, Kind); Query.BindText(3, Snapshot); Query.Execute; finally Query.Free; end;
      // Reconciliation can remove many rows at once. Recount from the covering
      // index once at successful EOF; retain the previous complete totals while
      // bounded ingestion batches are still arriving or if refresh is cancelled.
      Query := FConnection.Prepare('UPDATE catalog_counts SET cached_count=0 WHERE source_key=?1 AND (?2='''' OR kind=?2)');
      try Query.BindText(1, Scope); Query.BindText(2, Kind); Query.Execute; finally Query.Free; end;
      Query := FConnection.Prepare(LibraryCategoryRecountSQL);
      try Query.BindText(1, Scope); Query.BindText(2, Kind); Query.Execute; finally Query.Free; end;
      Query := FConnection.Prepare('UPDATE catalog_counts SET complete_count=cached_count,last_complete_utc=?3 WHERE source_key=?1 AND (?2='''' OR kind=?2)');
      try Query.BindText(1, Scope); Query.BindText(2, Kind); Query.BindInt64(3, DateTimeToUnix(Now, False)); Query.Execute; finally Query.Free; end;
      Query := FConnection.Prepare('INSERT INTO source_sections(source_key,kind,complete,last_sync) VALUES(?1,?2,1,?3) ON CONFLICT(source_key,kind) DO UPDATE SET complete=1,last_sync=excluded.last_sync');
      try Query.BindText(1, Scope); Query.BindText(2, Kind); Query.BindInt64(3, DateTimeToUnix(Now, False)); Query.Execute; finally Query.Free; end;
      Query := FConnection.Prepare('UPDATE sources SET last_sync=?2,complete=CASE WHEN ?3='''' THEN 1 ELSE complete END WHERE source_key=?1');
      try Query.BindText(1, Scope); Query.BindInt64(2, DateTimeToUnix(Now, False)); Query.BindText(3, Kind); Query.Execute; finally Query.Free; end;
      if Kind = '' then
      begin
        Query := FConnection.Prepare('INSERT INTO source_sections(source_key,kind,complete,last_sync) SELECT source_key,kind,1,?2 FROM catalog_counts WHERE source_key=?1 GROUP BY source_key,kind ON CONFLICT(source_key,kind) DO UPDATE SET complete=1,last_sync=excluded.last_sync');
        try Query.BindText(1, Scope); Query.BindInt64(2, DateTimeToUnix(Now, False)); Query.Execute; finally Query.Free; end;
        SetMeta('catalog_cards_v2:' + Scope, '1');
      end;
      // Provider title catalogs do not enumerate every episode of every series.
      // Keep lazily imported records without claiming their global total.
      for var PartialKind in IncompleteKinds do
      begin
        Query := FConnection.Prepare('INSERT INTO source_sections(source_key,kind,complete,last_sync) VALUES(?1,?2,0,0) ON CONFLICT(source_key,kind) DO UPDATE SET complete=0,last_sync=0');
        try Query.BindText(1, Scope); Query.BindText(2, PartialKind); Query.Execute; finally Query.Free; end;
        Query := FConnection.Prepare('UPDATE catalog_counts SET complete_count=-1,last_complete_utc=0 WHERE source_key=?1 AND kind=?2');
        try Query.BindText(1, Scope); Query.BindText(2, PartialKind); Query.Execute; finally Query.Free; end;
      end;
    end;
    var Delete := FConnection.Prepare('DELETE FROM sync_runs WHERE token=?1');
    try Delete.BindText(1, Snapshot); Delete.Execute; finally Delete.Free; end;
    if Successful then SetMeta('channel-group-revision',TGUID.NewGuid.ToString);
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

procedure TLibraryDatabase.SaveSnapshot(const Scope, Kind: string;
  const Entries: TArray<TLibraryEntry>; CompleteSnapshot, OnlyNew: Boolean);
begin
  if CompleteSnapshot and OnlyNew then raise EArgumentException.Create('An insert-only import cannot be a complete snapshot');
  var Token := '';
  if CompleteSnapshot then Token := BeginSnapshot(Scope, Kind);
  try
    var Offset := 0;
    while Offset < Length(Entries) do
    begin
      var Count := Min(512, Length(Entries) - Offset);
      SaveBatch(Scope, Copy(Entries, Offset, Count), Token, OnlyNew);
      Inc(Offset, Count);
    end;
    if Token <> '' then FinishSnapshot(Scope, Kind, Token, True);
  except
    if Token <> '' then
      try FConnection.SetTimeLimitMS(2000); FinishSnapshot(Scope, Kind, Token, False); except end;
    raise;
  end;
end;

function TLibraryDatabase.ReadEntry(Statement: TSQLiteStatement): TLibraryEntry;
begin
  Result := Default(TLibraryEntry);
  Result.SourceKey := Statement.ColumnText(0); Result.ItemKey := Statement.ColumnText(1);
  Result.ProviderID := Statement.ColumnText(2); Result.CategoryKey := Statement.ColumnText(3);
  Result.Kind := Statement.ColumnText(4); Result.Title := Statement.ColumnText(5);
  Result.Group := Statement.ColumnText(6); Result.AddedUTC := Statement.ColumnInt64(7);
  Result.Radio := Statement.ColumnInt64(8) <> 0; Result.Favorite := Statement.ColumnInt64(9) <> 0;
  Result.PositionMS := Statement.ColumnInt64(10); Result.DurationMS := Statement.ColumnInt64(11);
  Result.RemainingMS := Max(Int64(0), Result.DurationMS - Result.PositionMS);
  Result.CanonicalKey := Statement.ColumnText(12); Result.SeriesKey := Statement.ColumnText(13);
  Result.SeasonNumber := Statement.ColumnInt64(14); Result.EpisodeNumber := Statement.ColumnInt64(15);
  Result.TMDBID := Statement.ColumnInt64(16); Result.Year := Statement.ColumnInt64(17);
  Result.IdentityConfidence := Statement.ColumnInt64(18); Result.LastPlayedUTC := Statement.ColumnInt64(19);
  Result.Watchlist := Statement.ColumnInt64(20) <> 0; Result.Watched := Statement.ColumnInt64(21) <> 0;
  Result.Missing := Statement.ColumnInt64(22) <> 0;
end;

function TLibraryDatabase.ReadCardEntry(Statement: TSQLiteStatement): TLibraryEntry;
begin
  Result := ReadEntry(Statement);
  Result.RowID := Statement.ColumnInt64(23); Result.NormalizedTitle := Statement.ColumnText(24);
  Result.TvgID := Statement.ColumnText(26); Result.Rating := Statement.ColumnInt64(27) / 1000.0;
  Result.QualityRank := Statement.ColumnInt64(28); Result.Synopsis := Statement.ColumnText(29);
  Result.RatingSource := Statement.ColumnText(30); Result.ContainerExtension := Statement.ColumnText(31);
  Result.Capabilities.Radio := Result.Radio; Result.Capabilities.AddedUTC := Result.AddedUTC;
  FConnection.CheckCancelled;
  ReadArtwork(Statement.ColumnText(25), Result);
end;

procedure TLibraryDatabase.EnsureProfile(const ProfileID: string);
begin
  if not ValidProfile(ProfileID) then raise EArgumentException.Create('Invalid profile identity');
  var Query := FConnection.Prepare('SELECT 1 FROM profiles WHERE profile_id=?1');
  try
    Query.BindText(1, ProfileID);
    if not Query.Step then raise EArgumentException.Create('Profile does not exist');
  finally Query.Free; end;
end;

function TLibraryDatabase.QueryPage(const Scopes: TArray<string>; const Search: string;
  Mode: TLibraryMode; const ProfileID: string; Limit, Offset: Integer): TLibraryResult;
begin
  Result := Default(TLibraryResult); Result.PartialCoverage := True;
  if FHasFTS then Result.Backend := 'SQLite FTS5' else Result.Backend := 'SQLite indexed prefix';
  if (Length(Scopes) = 0) or (Length(Scopes) > 64) then Exit;
  EnsureProfile(ProfileID);
  Limit := EnsureRange(Limit, 1, 500); Offset := EnsureRange(Offset, 0, 1000000);
  FConnection.SetTimeLimitMS(3000);
  var ScopeSQL := '';
  for var I := 0 to High(Scopes) do
  begin
    if not ValidLibraryKey(Scopes[I]) then raise EArgumentException.Create('Invalid library scope');
    if I > 0 then ScopeSQL := ScopeSQL + ',';
    ScopeSQL := ScopeSQL + '?' + IntToStr(I + 3);
  end;
  var QueryText := FTSQuery(Search);
  var FromSQL := LibraryPageFromSQL;
  // Across several sources, SQLite otherwise sorts every matching source row
  // before LIMIT. Read the ordered global index and stop after the requested
  // page. Sparse/unavailable sources remain bounded by the query deadline.
  if ((QueryText = '') or not FHasFTS) and (Length(Scopes) > 1) and
     (Mode in [lmSearch, lmRadio, lmUnwatched]) then FromSQL := LibraryTitlePageFromSQL;
  if (QueryText = '') and (Mode in [lmRecentlyAdded, lmRecommendations]) then
    FromSQL := LibraryAddedPageFromSQL;
  if Mode=lmHistory then FromSQL := LibraryCatalogHistoryFromSQL + LibraryCatalogStateJoinSQL + LibraryCatalogHistoryJoinSQL;
  var SQL := LibrarySelectSQL + FromSQL;
  if (QueryText <> '') and FHasFTS then SQL := SQL + LibraryFTSJoinSQL;
  SQL := SQL + 'WHERE i.missing=0 AND i.source_key IN (' + ScopeSQL + ') ';
  if QueryText <> '' then
  begin
    if FHasFTS then SQL := SQL + LibraryFTSFilterSQL
    else SQL := SQL + LibraryPrefixFilterSQL;
  end
  else SQL := SQL + LibraryEmptySearchSQL;
  case Mode of
    lmFavorites: SQL := SQL + LibraryFavoritesFilterSQL;
    lmRecentlyAdded: SQL := SQL + LibraryRecentFilterSQL;
    lmContinueWatching: SQL := SQL + LibraryContinueFilterSQL;
    lmRadio: SQL := SQL + LibraryRadioFilterSQL;
    lmWatchlist: SQL := SQL + LibraryWatchlistFilterSQL;
    lmHistory: SQL := SQL + LibraryCatalogHistoryFilterSQL;
    lmUnwatched: SQL := SQL + LibraryUnwatchedFilterSQL;
    lmRecommendations: SQL := SQL + LibraryRecommendationsFilterSQL;
  end;
  case Mode of
    lmRecentlyAdded, lmRecommendations: SQL := SQL + LibraryOrderAddedSQL;
    lmContinueWatching: SQL := SQL + LibraryOrderHistorySQL;
    lmHistory: SQL := SQL + LibraryCatalogHistoryOrderSQL;
  else
    if (QueryText <> '') and FHasFTS then SQL := SQL + LibraryOrderRankSQL
    else SQL := SQL + LibraryOrderTitleSQL;
  end;
  SQL := SQL + 'LIMIT ?' + IntToStr(Length(Scopes) + 3) + ' OFFSET ?' + IntToStr(Length(Scopes) + 4);
  var Query := FConnection.Prepare(SQL);
  var Rows := TList<TLibraryEntry>.Create;
  try
    Query.BindText(1, ProfileID);
    if (QueryText <> '') and not FHasFTS then QueryText := NormalizeLibraryText(Copy(Search, 1, 256));
    Query.BindText(2, QueryText);
    for var I := 0 to High(Scopes) do Query.BindText(I + 3, Scopes[I]);
    Query.BindInt64(Length(Scopes) + 3, Limit + 1); Query.BindInt64(Length(Scopes) + 4, Offset);
    while Query.Step do
    begin
      if Rows.Count = Limit then begin Result.HasMore := True; Break; end;
      Rows.Add(ReadEntry(Query));
    end;
    Result.Entries := Rows.ToArray; Result.CachedMatches := Rows.Count;
    Result.NextOffset := Offset + Rows.Count;
  finally Rows.Free; Query.Free; end;
  var Coverage := FConnection.Prepare('SELECT complete FROM sources WHERE source_key=?1');
  try
    Result.PartialCoverage := False;
    for var Scope in Scopes do
    begin
      Coverage.BindText(1, Scope);
      if Coverage.Step then
      begin
        Inc(Result.ReadSources);
        if Coverage.ColumnInt64(0) = 0 then Result.PartialCoverage := True;
      end
      else Result.PartialCoverage := True;
      Coverage.Reset;
    end;
  finally Coverage.Free; end;
end;

function CatalogSort(const Request: TLibraryCatalogQuery): Integer;
begin
  Result := Request.Sort;
  if Result = 0 then
    case Request.Mode of
      lmRecentlyAdded, lmRecommendations: Result := 4;
      lmContinueWatching, lmHistory: Result := 5;
    end;
end;

function CatalogNeedsState(Mode: TLibraryMode): Boolean;
begin
  Result := Mode in [lmFavorites, lmContinueWatching, lmWatchlist, lmHistory, lmUnwatched, lmRecommendations];
end;

function CatalogNeedsHistory(const Request: TLibraryCatalogQuery): Boolean;
begin Result := (Request.Mode=lmHistory) or (CatalogSort(Request)=5); end;

procedure TLibraryDatabase.CheckCatalogQuery(const Request: TLibraryCatalogQuery);
begin
  if not ValidLibraryKey(Request.Scope) or ((Request.Kind <> '') and not KindAllowed(Request.Kind)) or
    (Length(Request.CategoryKey) > 2048) or (Length(Request.Search) > 256) or
    (Request.Sort < 0) or (Request.Sort > 3) or (Request.Offset < 0) or (Request.Offset > 10000000) or
    IsNan(Request.MinRating) or IsInfinite(Request.MinRating) or
    (Request.MinRating < 0) or (Request.MinRating > 10) or
    (Request.QualityRank < 0) or (Request.QualityRank > 5) or (Length(Request.AllowedCategories) > 20000) then
    raise EArgumentException.Create('Invalid catalog page request');
  EnsureProfile(Request.ProfileID);
  if Request.Cursor.Valid and ((Request.Cursor.Sort <> CatalogSort(Request)) or
    (Request.Cursor.RowID <= 0) or (Length(Request.Cursor.Title) > 4096)) then
    raise EArgumentException.Create('Invalid catalog page cursor');
  if Request.RestrictCategories then
  begin
    // Category authorization is applied in SQL before LIMIT/count, not after a
    // page is chosen. A TEMP set avoids SQLite's parameter limit and stays on
    // this worker-owned connection; it never changes the persistent database.
    FConnection.Exec('CREATE TEMP TABLE IF NOT EXISTS catalog_allowed_categories(category_key TEXT PRIMARY KEY) WITHOUT ROWID; DELETE FROM temp.catalog_allowed_categories;');
    var Insert := FConnection.Prepare('INSERT OR IGNORE INTO temp.catalog_allowed_categories VALUES(?1)');
    try
      for var Category in Request.AllowedCategories do
      begin
        if Length(Category) > 2048 then raise EArgumentException.Create('Invalid allowed category');
        Insert.BindText(1, Category); Insert.Execute; Insert.Reset;
      end;
    finally Insert.Free; end;
  end;
end;

function TLibraryDatabase.CatalogWhereSQL(const Request: TLibraryCatalogQuery; WithCursor: Boolean): string;
begin
  Result := LibraryCatalogBaseWhereSQL;
  if Request.Kind <> '' then Result := Result + 'AND i.kind=?3 ';
  if Request.ExactCategory then Result := Result + 'AND i.category_key=?4 ';
  if FTSQuery(Request.Search) <> '' then
  begin
    if FHasFTS then Result := Result + 'AND items_fts MATCH ?5 '
    else Result := Result + 'AND i.normalized_title>=?5 AND i.normalized_title<?5||char(1114111) ';
  end;
  if Request.MinRating > 0 then Result := Result + 'AND i.rating_milli>=?6 ';
  if Request.QualityRank > 0 then Result := Result + 'AND i.quality_rank=?7 ';
  if Request.RestrictCategories then Result := Result + 'AND i.category_key IN (SELECT category_key FROM temp.catalog_allowed_categories) ';
  case Request.Mode of
    lmFavorites: Result := Result + LibraryFavoritesFilterSQL;
    lmRecentlyAdded: Result := Result + LibraryRecentFilterSQL;
    lmContinueWatching: Result := Result + LibraryContinueFilterSQL;
    lmRadio: Result := Result + LibraryRadioFilterSQL;
    lmWatchlist: Result := Result + LibraryWatchlistFilterSQL;
    lmHistory: Result := Result + LibraryCatalogHistoryFilterSQL;
    lmUnwatched: Result := Result + LibraryUnwatchedFilterSQL;
    lmRecommendations: Result := Result + LibraryRecommendationsFilterSQL;
  end;
  if WithCursor and Request.Cursor.Valid then
    case CatalogSort(Request) of
      0: Result := Result + 'AND i.row_id>?11 ';
      1: Result := Result + LibraryCatalogTitleAfterSQL;
      2: Result := Result + LibraryCatalogTitleBeforeSQL;
      3: if Request.Kind = 'Live TV' then Result := Result + LibraryCatalogQualityAfterSQL
         else Result := Result + LibraryCatalogRatingAfterSQL;
      4: Result := Result + 'AND (i.added_utc<?12 OR (i.added_utc=?12 AND i.row_id>?11)) ';
      5: Result := Result + LibraryCatalogHistoryAfterSQL;
    end;
end;

procedure TLibraryDatabase.BindCatalogQuery(Statement: TSQLiteStatement;
  const Request: TLibraryCatalogQuery; ForPage: Boolean);
begin
  Statement.BindText(1, Request.ProfileID); Statement.BindText(2, Request.Scope);
  if Request.Kind <> '' then Statement.BindText(3, Request.Kind);
  if Request.ExactCategory then Statement.BindText(4, Request.CategoryKey);
  if FTSQuery(Request.Search) <> '' then
  begin
    if FHasFTS then Statement.BindText(5, FTSQuery(Request.Search))
    else Statement.BindText(5, NormalizeLibraryText(Request.Search));
  end;
  if Request.MinRating > 0 then Statement.BindInt64(6, Ceil(Request.MinRating * 1000));
  if Request.QualityRank > 0 then Statement.BindInt64(7, Request.QualityRank);
  if ForPage then
  begin
    Statement.BindInt64(8, EnsureRange(Request.Limit, 1, 500) + 1);
    if Request.Cursor.Valid then Statement.BindInt64(9, 0) else Statement.BindInt64(9, Request.Offset);
    if Request.Cursor.Valid then
    begin
      Statement.BindInt64(11, Request.Cursor.RowID);
      case CatalogSort(Request) of
        1, 2: Statement.BindText(10, Request.Cursor.Title);
        3, 4, 5: Statement.BindInt64(12, Request.Cursor.Rank);
      end;
    end;
  end;
end;

function TLibraryDatabase.CatalogComplete(const Scope, Kind: string): Boolean;
begin
  var Query := FConnection.Prepare('SELECT CASE WHEN ?2='''' THEN s.complete=1 AND NOT EXISTS(SELECT 1 FROM source_sections k WHERE k.source_key=s.source_key AND k.kind<>'''' AND k.complete=0) ELSE COALESCE((SELECT k.complete FROM source_sections k WHERE k.source_key=s.source_key AND k.kind=?2),s.complete) END FROM sources s WHERE s.source_key=?1');
  try Query.BindText(1, Scope); Query.BindText(2, Kind); Result := Query.Step and (Query.ColumnInt64(0) <> 0);
  finally Query.Free; end;
end;

function TLibraryDatabase.CatalogGroupRowsSQL(const Request:TLibraryCatalogQuery):string;
begin
  // Filter ALL source rows by profile/category/search before grouping. Doing
  // this after LIMIT would lose rows and break counts/cursors across pages.
  var FromSQL:=LibraryCatalogRowsFromSQL;
  if Request.Mode=lmHistory then FromSQL:=LibraryCatalogHistoryFromSQL;
  Result:='SELECT MIN(i.row_id) AS row_id,COUNT(*) AS variant_count '+FromSQL;
  if CatalogNeedsState(Request.Mode) then Result:=Result+LibraryCatalogStateJoinSQL;
  if CatalogNeedsHistory(Request) then Result:=Result+LibraryCatalogHistoryJoinSQL;
  if (FTSQuery(Request.Search)<>'') and FHasFTS then Result:=Result+LibraryFTSJoinSQL;
  Result:=Result+CatalogWhereSQL(Request,False)+'GROUP BY '+LibraryChannelGroupKeySQL;
end;

function TLibraryDatabase.CatalogGroupCacheKey(const Request:TLibraryCatalogQuery):string;
begin
  Result:='';
  // State-sensitive views deliberately keep fresh SQL. Their favorite/history
  // writes can originate outside SaveBatch and must never reuse a stale grant.
  if not Request.GroupChannels or (Request.Kind<>'Live TV') or
    not (Request.Mode in [lmSearch,lmRadio]) or
    not (CatalogSort(Request) in [0..3]) then Exit;
  var Hash:=THashSHA2.Create;
  var Values:TArray<string>:=[Request.Scope,Request.ProfileID,Request.Kind,Request.CategoryKey,
    Request.Search,IntToStr(Request.Sort),IntToStr(Ord(Request.Mode)),
    IntToStr(Ceil(Request.MinRating*1000)),IntToStr(Request.QualityRank),
    IntToStr(Ord(Request.ExactCategory)),IntToStr(Ord(Request.RestrictCategories))];
  Values:=Values+Request.AllowedCategories;
  for var Value in Values do
  begin
    var Bytes:=TEncoding.UTF8.GetBytes(IntToStr(Length(Value))+':'+Value+#0);
    Hash.Update(Bytes[0],Length(Bytes));
  end;
  Result:=LowerCase(Hash.HashAsString);
end;

function TLibraryDatabase.FindCatalogGroupCache(const Key:string):Integer;
begin
  Result:=0;if Key='' then Exit;
  var Query:=FConnection.Prepare('SELECT slot,group_count FROM channel_group_cache WHERE signature=?1 AND revision=(SELECT value FROM library_meta WHERE key=''channel-group-revision'')');
  try
    Query.BindText(1,Key);
    if Query.Step then
    begin
      Result:=Query.ColumnInt64(0);
      if Query.ColumnInt64(1)<0 then Result:=-Result; // bounded negative cache
    end;
  finally Query.Free;end;
end;

procedure TLibraryDatabase.PrepareCatalogGroupCache(const Request:TLibraryCatalogQuery;const Key:string);
begin
  if (Key='') or (FindCatalogGroupCache(Key)<>0) then Exit;
  try
    FConnection.BeginWrite;
    try
      if FindCatalogGroupCache(Key)<>0 then begin FConnection.Commit;Exit;end;
      var Slot:=1;
      if FConnection.ScalarInt64('SELECT COUNT(*) FROM channel_group_cache WHERE slot=1')=0 then Slot:=1
      else if FConnection.ScalarInt64('SELECT COUNT(*) FROM channel_group_cache WHERE slot=2')=0 then Slot:=2
      else Slot:=FConnection.ScalarInt64('SELECT slot FROM channel_group_cache ORDER BY built_utc,slot LIMIT 1');
      var SlotText:=IntToStr(Slot);
      FConnection.Exec('DELETE FROM channel_group_rows WHERE slot='+SlotText);
      FConnection.Exec('DELETE FROM channel_group_cache WHERE slot='+SlotText);
      var OrderSQL:='ORDER BY i.row_id';
      case Request.Sort of
        1:OrderSQL:='ORDER BY i.normalized_title,i.row_id';
        2:OrderSQL:='ORDER BY i.normalized_title DESC,i.row_id';
        3:OrderSQL:='ORDER BY i.quality_rank DESC,i.row_id';
      end;
      var Build:=FConnection.Prepare('INSERT INTO channel_group_rows(slot,ordinal,row_id,variant_count) '+
        'SELECT '+SlotText+',ROW_NUMBER() OVER('+OrderSQL+'),g.row_id,g.variant_count FROM ('+
        CatalogGroupRowsSQL(Request)+') g CROSS JOIN items i ON i.row_id=g.row_id LIMIT 250001');
      try BindCatalogQuery(Build,Request,False);Build.Execute;finally Build.Free;end;
      var Count:=FConnection.ScalarInt64('SELECT COUNT(*) FROM channel_group_rows WHERE slot='+SlotText);
      var Raw:=FConnection.ScalarInt64('SELECT COALESCE(SUM(variant_count),0) FROM channel_group_rows WHERE slot='+SlotText);
      if Count>250000 then
      begin FConnection.Exec('DELETE FROM channel_group_rows WHERE slot='+SlotText);Count:=-1;Raw:=0;end
      else if FConnection.ScalarInt64('SELECT COUNT(*) FROM channel_group_rows')>250000 then
      begin
        FConnection.Exec('DELETE FROM channel_group_rows WHERE slot<>'+SlotText);
        FConnection.Exec('DELETE FROM channel_group_cache WHERE slot<>'+SlotText);
      end;
      var Store:=FConnection.Prepare('INSERT INTO channel_group_cache VALUES(?1,?2,?3,?4,?5,?6)');
      try
        Store.BindInt64(1,Slot);Store.BindText(2,Key);Store.BindText(3,GetMeta('channel-group-revision'));
        Store.BindInt64(4,Count);Store.BindInt64(5,Raw);Store.BindInt64(6,DateTimeToUnix(Now,False));Store.Execute;
      finally Store.Free;end;
      FConnection.Commit;
    except FConnection.Rollback;raise;end;
  except
    // An optional cache must not block an otherwise readable library when a
    // provider writer owns the lock, storage permits reads only, or the disk
    // budget is full. Corruption and other I/O errors still propagate.
    on E:ESQLiteError do if not ((E.Code and $FF) in [5,6,8,13]) then raise;
  end;
end;

function TLibraryDatabase.CatalogPage(const Request: TLibraryCatalogQuery): TLibraryCatalogPage;
begin
  Result := Default(TLibraryCatalogPage); Result.Offset := Request.Offset; Result.Backend := 'SQLite catalog';
  CheckCatalogQuery(Request); FConnection.SetTimeLimitMS(3000);
  var GroupCacheKey:=CatalogGroupCacheKey(Request);PrepareCatalogGroupCache(Request,GroupCacheKey);
  FConnection.BeginRead;
  try
  var CachedSlot:=Max(0,FindCatalogGroupCache(GroupCacheKey));var CachedOrdinal:Int64:=0;
  if (CachedSlot>0) and Request.Cursor.Valid then
  begin
    var Locate:=FConnection.Prepare('SELECT ordinal FROM channel_group_rows WHERE slot=?1 AND row_id=?2');
    try
      Locate.BindInt64(1,CachedSlot);Locate.BindInt64(2,Request.Cursor.RowID);
      if Locate.Step then CachedOrdinal:=Locate.ColumnInt64(0) else CachedSlot:=0;
    finally Locate.Free;end;
  end;
  // Choose only row IDs before joining/decrypting card state. Random scrollbar
  // jumps scan an ordered index, not hundreds of thousands of large card rows.
  var Grouped:=Request.GroupChannels and (Request.Kind='Live TV');
  var HasSearch:=FHasFTS and (FTSQuery(Request.Search)<>'');
  // Match the search once, then look up the matching rows by primary key.
  // Otherwise the ordered cursor can make SQLite probe FTS per catalog row.
  var SearchFirst:=HasSearch and not Grouped and (Request.Mode<>lmHistory);
  var FromSQL := LibraryCatalogRowsFromSQL;
  if SearchFirst then FromSQL:='FROM items_fts f CROSS JOIN items i ON i.row_id=f.rowid '
  else if Request.Mode=lmHistory then FromSQL := LibraryCatalogHistoryFromSQL;
  var SQL := 'WITH catalog_page AS (SELECT i.row_id ' + FromSQL;
  if CachedSlot>0 then
    SQL:='WITH catalog_page AS (SELECT row_id,variant_count FROM channel_group_rows WHERE slot='+
      IntToStr(CachedSlot)+' AND ordinal>'+IntToStr(CachedOrdinal)+' ORDER BY ordinal LIMIT ?8 OFFSET ?9) '+
      LibrarySelectSQL+LibraryCatalogFieldsSQL+',p.variant_count '+LibraryCatalogOuterFromSQL
  else
  begin
  if Grouped then
    SQL:='WITH channel_groups AS ('+CatalogGroupRowsSQL(Request)+'), '+
      // CROSS JOIN fixes this bounded representative-to-primary-key order.
      // Otherwise SQLite may rescan a co-routine group CTE for every source
      // item. The group CTE already applied history/source/profile filters.
      'catalog_page AS (SELECT i.row_id,g.variant_count FROM channel_groups g '+
      'CROSS JOIN items i ON i.row_id=g.row_id ';
  if CatalogNeedsState(Request.Mode) then SQL := SQL + LibraryCatalogStateJoinSQL;
  if CatalogNeedsHistory(Request) then SQL := SQL + LibraryCatalogHistoryJoinSQL;
  if HasSearch and not SearchFirst then SQL := SQL + LibraryFTSJoinSQL;
  SQL := SQL + CatalogWhereSQL(Request, True);
  var OrderSQL := '';
  case CatalogSort(Request) of
    0: OrderSQL := 'ORDER BY i.row_id ';
    1: OrderSQL := LibraryOrderTitleSQL;
    2: OrderSQL := 'ORDER BY i.normalized_title DESC,i.row_id ';
    3: if Request.Kind = 'Live TV' then OrderSQL := 'ORDER BY i.quality_rank DESC,i.row_id '
       else OrderSQL := 'ORDER BY i.rating_milli DESC,i.row_id ';
    4: OrderSQL := LibraryOrderAddedSQL;
    5: OrderSQL := LibraryCatalogHistoryOrderSQL;
  end;
  SQL := SQL + OrderSQL + 'LIMIT ?8 OFFSET ?9) ' + LibrarySelectSQL + LibraryCatalogFieldsSQL;
  if CatalogNeedsHistory(Request) then SQL := SQL + ',COALESCE(NULLIF(u.last_played,0),-h.ordinal,0) ';
  if Grouped then SQL:=SQL+',p.variant_count ';
  SQL := SQL + LibraryCatalogOuterFromSQL;
  if CatalogNeedsHistory(Request) then SQL := SQL + LibraryCatalogHistoryJoinSQL;
  SQL := SQL + OrderSQL;
  end;
  if CachedSlot>0 then
  begin
    // Restore the cached ordinal order after the bounded card join.
    SQL:=SQL+'JOIN channel_group_rows cached_order ON cached_order.slot='+IntToStr(CachedSlot)+
      ' AND cached_order.row_id=i.row_id ORDER BY cached_order.ordinal';
  end;
  var Query := FConnection.Prepare(SQL);
  var Rows := TList<TLibraryEntry>.Create;
  try
    if CachedSlot>0 then
    begin
      Query.BindText(1,Request.ProfileID);Query.BindInt64(8,EnsureRange(Request.Limit,1,500)+1);
      if Request.Cursor.Valid then Query.BindInt64(9,0) else Query.BindInt64(9,Request.Offset);
    end
    else BindCatalogQuery(Query, Request, True);
    while Query.Step do
    begin
      if Rows.Count = EnsureRange(Request.Limit, 1, 500) then begin Result.HasMore := True; Break; end;
      var Row := ReadCardEntry(Query);
      if CatalogNeedsHistory(Request) then Row.HistoryOrder := Query.ColumnInt64(32);
      Rows.Add(Row);
      var Variants:=1;
      if Grouped then Variants:=Query.ColumnInt64(32+Ord(CatalogNeedsHistory(Request)));
      Result.VariantCounts:=Result.VariantCounts+[Max(1,Variants)];
      Result.NextCursor.Valid := True; Result.NextCursor.Sort := CatalogSort(Request);
      Result.NextCursor.Title := Row.NormalizedTitle; Result.NextCursor.RowID := Row.RowID;
      case CatalogSort(Request) of
        3: if Request.Kind = 'Live TV' then Result.NextCursor.Rank := Row.QualityRank
           else Result.NextCursor.Rank := Query.ColumnInt64(27);
        4: Result.NextCursor.Rank := Row.AddedUTC;
        5: Result.NextCursor.Rank := Row.HistoryOrder;
      end;
    end;
    Result.Entries := Rows.ToArray;
  finally Rows.Free; Query.Free; end;
  finally FConnection.Commit;end;
end;

function TLibraryDatabase.CategoryCounts(const Scope, Kind: string): TArray<TLibraryCategory>;
begin
  if not ValidLibraryKey(Scope) or ((Kind <> '') and not KindAllowed(Kind)) then
    raise EArgumentException.Create('Invalid category count scope');
  FConnection.SetTimeLimitMS(3000);
  var Query := FConnection.Prepare(LibraryCategorySelectSQL);
  var Rows := TList<TLibraryCategory>.Create;
  try
    Query.BindText(1, Scope); Query.BindText(2, Kind);
    while Query.Step do
    begin
      var Row := Default(TLibraryCategory); Row.SourceKey := Scope;
      Row.Kind := Query.ColumnText(0); Row.CategoryKey := Query.ColumnText(1); Row.Title := Query.ColumnText(2);
      Row.CachedCount := Query.ColumnInt64(3); Row.TotalCount := Query.ColumnInt64(4);
      Row.LastCompleteUTC := Query.ColumnInt64(5); Row.Complete := Query.ColumnInt64(6) <> 0;
      Row.SourceComplete := Query.ColumnInt64(7) <> 0;
      Row.CardMetadataReady := Query.ColumnInt64(8) <> 0;
      if Row.Complete then Row.TotalCount := Row.CachedCount;
      Row.Stale := not Row.Complete and (Row.TotalCount >= 0);
      Rows.Add(Row);
    end;
    Result := Rows.ToArray;
  finally Rows.Free; Query.Free; end;
end;

function TLibraryDatabase.SourceTitlesComplete(const Scope: string): Boolean;
begin
  if not ValidLibraryKey(Scope) then raise EArgumentException.Create('Invalid catalog source');
  var Query := FConnection.Prepare('SELECT 1 FROM sources s WHERE s.source_key=?1 AND s.complete=1 AND NOT EXISTS(SELECT 1 FROM source_sections k WHERE k.source_key=s.source_key AND k.kind IN (''Live TV'',''Movies / VOD'',''Series'') AND k.complete=0)');
  try Query.BindText(1, Scope); Result := Query.Step; finally Query.Free; end;
end;

function TLibraryDatabase.CatalogCount(const Request: TLibraryCatalogQuery; CountLimit: Int64): TLibraryCatalogCount;
begin
  Result := Default(TLibraryCatalogCount); Result.TotalCount := -1;
  CheckCatalogQuery(Request); FConnection.SetTimeLimitMS(3000);
  var GroupCacheKey:=CatalogGroupCacheKey(Request);PrepareCatalogGroupCache(Request,GroupCacheKey);
  FConnection.BeginRead;
  try
    var CachedSlot:=Max(0,FindCatalogGroupCache(GroupCacheKey));
    Result.Complete := CatalogComplete(Request.Scope, Request.Kind);
    // Determine coverage from the categories selected by this view. An omitted
    // lazy Episode section must not make a complete Movies view look partial.
    var SQL := LibraryCatalogCountSelectSQL;
    if Request.Kind <> '' then SQL := SQL + 'AND c.kind=?2 ';
    if Request.ExactCategory then SQL := SQL + 'AND c.category_key=?3 ';
    if Request.RestrictCategories then SQL := SQL + 'AND c.category_key IN (SELECT category_key FROM temp.catalog_allowed_categories) ';
    var Summary := FConnection.Prepare(SQL);
    try
      Summary.BindText(1, Request.Scope);
      if Request.Kind <> '' then Summary.BindText(2, Request.Kind);
      if Request.ExactCategory then Summary.BindText(3, Request.CategoryKey);
      if Summary.Step then
      begin
        Result.CachedCount := Summary.ColumnInt64(0); Result.LastCompleteUTC := Summary.ColumnInt64(3);
        if Summary.ColumnInt64(4) > 0 then
        begin
          var SelectedComplete := Summary.ColumnInt64(5) <> 0;
          if (Request.Kind <> '') or Request.RestrictCategories or Request.ExactCategory then
            Result.Complete := SelectedComplete
          else Result.Complete := Result.Complete and SelectedComplete;
        end;
        if Result.Complete then Result.TotalCount := Result.CachedCount
        else if (Summary.ColumnInt64(1) = 0) and (Result.LastCompleteUTC > 0) then Result.TotalCount := Summary.ColumnInt64(2);
      end;
    finally Summary.Free; end;
    var FilteredCount:=(FTSQuery(Request.Search) <> '') or (Request.MinRating > 0) or
      (Request.QualityRank > 0) or (Request.Mode <> lmSearch);
    // A valid grouped cache was built with these exact filters and contains
    // both counts. Do not scan all matching raw rows again for every counter.
    if FilteredCount and (CachedSlot=0) then
    begin
      var FromSQL := LibraryCatalogRowsFromSQL;
      if Request.Mode=lmHistory then FromSQL := LibraryCatalogHistoryFromSQL;
      SQL := 'SELECT COUNT(*) ' + FromSQL;
      if CatalogNeedsState(Request.Mode) then SQL := SQL + LibraryCatalogStateJoinSQL;
      if CatalogNeedsHistory(Request) then SQL := SQL + LibraryCatalogHistoryJoinSQL;
      if (FTSQuery(Request.Search) <> '') and FHasFTS then SQL := SQL + LibraryFTSJoinSQL;
      SQL := SQL + CatalogWhereSQL(Request, False);
      // A broad match on a large library costs one row probe per match. With
      // CountLimit the scan stops at the cap; the caller follows up exactly.
      var Capped := (CountLimit > 0) and not (Request.GroupChannels and (Request.Kind='Live TV'));
      if Capped then SQL := 'SELECT COUNT(*) FROM (SELECT 1 ' + Copy(SQL, Length('SELECT COUNT(*) ')+1, MaxInt) +
        ' LIMIT ' + IntToStr(CountLimit) + ')';
      var Query := FConnection.Prepare(SQL);
      try
        BindCatalogQuery(Query, Request, False);
        if Query.Step then Result.CachedCount := Query.ColumnInt64(0);
        Result.Estimated := Capped and (Result.CachedCount >= CountLimit);
        if Result.Complete and not Result.Estimated then Result.TotalCount := Result.CachedCount else Result.TotalCount := -1;
      finally Query.Free; end;
    end;
    Result.RawCachedCount:=Result.CachedCount;Result.RawTotalCount:=Result.TotalCount;
    if FilteredCount and not Result.Complete then Result.RawTotalCount:=-1;
    Result.Grouped:=Request.GroupChannels and (Request.Kind='Live TV');
    if Result.Grouped then
    begin
      var GroupSQL:='SELECT COUNT(*),COALESCE(SUM(variant_count),0) FROM ('+CatalogGroupRowsSQL(Request)+')';
      if CachedSlot>0 then GroupSQL:='SELECT group_count,raw_count FROM channel_group_cache WHERE slot='+IntToStr(CachedSlot);
      var Groups:=FConnection.Prepare(GroupSQL);
      try
        if CachedSlot=0 then BindCatalogQuery(Groups,Request,False);
        if Groups.Step then
        begin Result.CachedCount:=Groups.ColumnInt64(0);Result.RawCachedCount:=Groups.ColumnInt64(1);end;
      finally Groups.Free;end;
      if Result.Complete then
      begin Result.TotalCount:=Result.CachedCount;Result.RawTotalCount:=Result.RawCachedCount;end
      else Result.TotalCount:=-1; // unseen variants cannot be guessed from the raw last-known count
    end;
    Result.Stale := not Result.Complete and (Result.TotalCount >= 0);
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

function TLibraryDatabase.ReadPage(const Scope: string; AfterRowID: Int64;
  Limit: Integer; out NextRowID: Int64): TArray<TLibraryEntry>;
begin
  if not ValidLibraryKey(Scope) then raise EArgumentException.Create('Invalid library scope');
  NextRowID := AfterRowID; Limit := EnsureRange(Limit, 1, 512);
  var Query := FConnection.Prepare(LibrarySelectSQL + LibraryReadPageSQL);
  var Rows := TList<TLibraryEntry>.Create;
  try
    Query.BindText(1, Scope); Query.BindInt64(2, Max(Int64(0), AfterRowID)); Query.BindInt64(3, Limit);
    while Query.Step do begin Rows.Add(ReadEntry(Query)); NextRowID := Query.ColumnInt64(23); end;
    Result := Rows.ToArray;
  finally Rows.Free; Query.Free; end;
end;

function TLibraryDatabase.SourceExists(const Scope: string): Boolean;
begin
  var Query := FConnection.Prepare('SELECT 1 FROM sources WHERE source_key=?1');
  try Query.BindText(1, Scope); Result := Query.Step; finally Query.Free; end;
end;

function TLibraryDatabase.LoadStates(const ProfileID: string;
  const Keys: TArray<string>): TArray<TLibraryEntry>;
begin
  EnsureProfile(ProfileID);
  // One connection and one prepared lookup, no SQL string growth per channel.
  // Values are bounded by the caller's current page; huge exports must page keys.
  if Length(Keys) > 50000 then raise EArgumentException.Create('State batch exceeds bounds');
  FConnection.SetTimeLimitMS(5000);
  var Query := FConnection.Prepare(LibraryStateSelectSQL);
  var Rows := TList<TLibraryEntry>.Create;
  var Seen := TDictionary<string, Boolean>.Create;
  try
    for var Key in Keys do
    begin
      if not ValidLibraryKey(Key) then Continue;
      if Seen.ContainsKey(Key) then Continue;
      Seen.Add(Key, True);
      Query.BindText(1, ProfileID); Query.BindText(2, Key);
      if Query.Step then
      begin
        var Row := Default(TLibraryEntry);
        Row.ItemKey := Query.ColumnText(0); Row.Favorite := Query.ColumnInt64(1) <> 0;
        Row.Watchlist := Query.ColumnInt64(2) <> 0; Row.Watched := Query.ColumnInt64(3) <> 0;
        Row.PositionMS := Query.ColumnInt64(4); Row.DurationMS := Query.ColumnInt64(5);
        Row.RemainingMS := Max(Int64(0), Row.DurationMS - Row.PositionMS);
        Row.LastPlayedUTC := Query.ColumnInt64(6); Rows.Add(Row);
      end;
      Query.Reset;
    end;
    Result := Rows.ToArray;
  finally Seen.Free; Rows.Free; Query.Free; end;
end;

function TLibraryDatabase.GetState(const ProfileID, ItemKey: string): TLibraryEntry;
begin
  if not ValidLibraryKey(ItemKey) then raise EArgumentException.Create('Invalid state item identity');
  Result := Default(TLibraryEntry); Result.ItemKey := ItemKey;
  var Rows := LoadStates(ProfileID, [ItemKey]);
  if Length(Rows) > 0 then Result := Rows[0];
end;

function TLibraryDatabase.FindItem(const SourceKey, ItemKey, ProfileID: string; out Entry: TLibraryEntry): Boolean;
begin
  Entry := Default(TLibraryEntry);
  if not ValidLibraryKey(SourceKey) or not ValidLibraryKey(ItemKey) then
    raise EArgumentException.Create('Invalid current item identity');
  FConnection.SetTimeLimitMS(3000);
  EnsureProfile(ProfileID);
  var Query := FConnection.Prepare(LibrarySelectSQL + LibraryCatalogFieldsSQL + LibraryFindItemSQL);
  try
    Query.BindText(1, ProfileID); Query.BindText(2, SourceKey); Query.BindText(3, ItemKey);
    Result := Query.Step;
    if Result then Entry := ReadCardEntry(Query);
  finally Query.Free; end;
end;

procedure RewriteEffectiveMetadata(Database: TLibraryDatabase; const ItemKey, ExpectedKind: string; TMDBID: Integer);
begin
  var Query := Database.Connection.Prepare(LibrarySelectSQL +
    ',i.provider_tmdb_id FROM items i LEFT JOIN user_state u ON 0 WHERE i.item_key=?1');
  var Entry: TLibraryEntry;
  try
    Query.BindText(1, ItemKey);
    if not Query.Step then Exit;
    Entry := Database.ReadEntry(Query);
    if (ExpectedKind <> '') and (Entry.Kind <> ExpectedKind) then
      raise EArgumentException.Create('Metadata correction kind does not match the item');
    if TMDBID < 0 then Entry.TMDBID := Query.ColumnInt64(23) else Entry.TMDBID := TMDBID;
    Entry.CanonicalKey := ''; Entry.IdentityConfidence := 0;
  finally Query.Free; end;
  var Confidence: Integer; var Canonical := CanonicalContentKey(Entry, Confidence);
  Query := Database.Connection.Prepare('UPDATE items SET tmdb_id=?2,canonical_key=?3,confidence=?4 WHERE item_key=?1');
  try
    Query.BindText(1, ItemKey); Query.BindInt64(2, Entry.TMDBID); Query.BindText(3, Canonical);
    Query.BindInt64(4, Confidence); Query.Execute;
  finally Query.Free; end;
  Database.SetMeta('channel-group-revision',TGUID.NewGuid.ToString);
end;

procedure TLibraryDatabase.SetMetadataMatch(const ItemKey: string; TMDBID: Integer; const Kind: string);
begin
  if not ValidLibraryKey(ItemKey) or (TMDBID <= 0) or not KindAllowed(Kind) or (Kind = 'Live TV') then
    raise EArgumentException.Create('Invalid metadata correction');
  FConnection.BeginWrite;
  try
    RewriteEffectiveMetadata(Self, ItemKey, Kind, TMDBID);
    var Query := FConnection.Prepare(LibraryMetadataWriteSQL);
    try
      Query.BindText(1, ItemKey); Query.BindText(2, Kind); Query.BindInt64(3, TMDBID);
      Query.BindInt64(4, DateTimeToUnix(Now, False)); Query.Execute;
    finally Query.Free; end;
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

procedure TLibraryDatabase.ClearMetadataMatch(const ItemKey: string);
begin
  if not ValidLibraryKey(ItemKey) then raise EArgumentException.Create('Invalid metadata identity');
  FConnection.BeginWrite;
  try
    RewriteEffectiveMetadata(Self, ItemKey, '', -1);
    var Query := FConnection.Prepare('DELETE FROM metadata_overrides WHERE item_key=?1');
    try Query.BindText(1, ItemKey); Query.Execute; finally Query.Free; end;
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

function TLibraryDatabase.MetadataMatch(const ItemKey, Kind: string): Integer;
begin
  if not ValidLibraryKey(ItemKey) then raise EArgumentException.Create('Invalid metadata identity');
  Result := 0;
  var Query := FConnection.Prepare(LibraryMetadataReadSQL);
  try Query.BindText(1, ItemKey); Query.BindText(2, Kind); if Query.Step then Result := Query.ColumnInt64(0);
  finally Query.Free; end;
end;

function TLibraryDatabase.Profiles: TArray<TLibraryProfile>;
begin
  var Query := FConnection.Prepare('SELECT profile_id,name FROM profiles ORDER BY created_utc,profile_id LIMIT 32');
  var Rows := TList<TLibraryProfile>.Create;
  try
    while Query.Step do
    begin var Row: TLibraryProfile; Row.ID := Query.ColumnText(0); Row.Name := Query.ColumnText(1); Rows.Add(Row); end;
    Result := Rows.ToArray;
  finally Rows.Free; Query.Free; end;
end;

function TLibraryDatabase.CreateProfile(const Name: string): string;
begin
  if (Trim(Name) = '') or (Length(Name) > 64) then raise EArgumentException.Create('Profile name must contain 1 to 64 characters');
  FConnection.BeginWrite;
  try
    if FConnection.ScalarInt64('SELECT COUNT(*) FROM profiles') >= 32 then raise EArgumentException.Create('Profile limit reached');
    Result := TGUID.NewGuid.ToString.Replace('{', '').Replace('}', '').Replace('-', '').ToLowerInvariant;
    var Query := FConnection.Prepare('INSERT INTO profiles(profile_id,name,created_utc) VALUES(?1,?2,?3)');
    try Query.BindText(1, Result); Query.BindText(2, Trim(Name)); Query.BindInt64(3, DateTimeToUnix(Now, False)); Query.Execute; finally Query.Free; end;
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

function TLibraryDatabase.ActiveProfile: string;
begin
  Result := GetMeta('active_profile');
  if Result = '' then Result := 'default';
  EnsureProfile(Result);
end;

procedure TLibraryDatabase.SetActiveProfile(const ID: string);
begin
  EnsureProfile(ID); SetMeta('active_profile', ID);
end;

procedure EnsureState(Connection: TSQLiteConnection; const ProfileID, ItemKey: string);
begin
  if not ValidLibraryKey(ItemKey) then raise EArgumentException.Create('Invalid library item identity');
  var Query := Connection.Prepare('INSERT OR IGNORE INTO user_state(profile_id,item_key) VALUES(?1,?2)');
  try Query.BindText(1, ProfileID); Query.BindText(2, ItemKey); Query.Execute; finally Query.Free; end;
end;

procedure WriteFlag(Database: TLibraryDatabase; const ProfileID, ItemKey, Field: string; Value: Boolean);
begin
  Database.EnsureProfile(ProfileID);
  Database.Connection.BeginWrite;
  try
    EnsureState(Database.Connection, ProfileID, ItemKey);
    var SQL := 'UPDATE user_state SET ' + Field + '=?3';
    if (Field = 'watched') and Value then SQL := SQL + ',position_ms=0';
    SQL := SQL + ' WHERE profile_id=?1 AND item_key=?2';
    var Query := Database.Connection.Prepare(SQL);
    try Query.BindText(1, ProfileID); Query.BindText(2, ItemKey); Query.BindInt64(3, Ord(Value)); Query.Execute; finally Query.Free; end;
    Database.Connection.Commit;
  except Database.Connection.Rollback; raise; end;
end;

procedure TLibraryDatabase.SetFavorite(const ProfileID, ItemKey: string; Value: Boolean);
begin WriteFlag(Self, ProfileID, ItemKey, 'favorite', Value); end;

procedure TLibraryDatabase.SetWatchlist(const ProfileID, ItemKey: string; Value: Boolean);
begin WriteFlag(Self, ProfileID, ItemKey, 'watchlist', Value); end;

procedure TLibraryDatabase.SetWatched(const ProfileID, ItemKey: string; Value: Boolean);
begin WriteFlag(Self, ProfileID, ItemKey, 'watched', Value); end;

procedure TLibraryDatabase.ApplyState(const Delta: TLibraryStateDelta);
begin
  ApplyStateBatch([Delta]);
end;

procedure BindStateDelta(Query: TSQLiteStatement; const Delta: TLibraryStateDelta);
begin
  var PositionMS := Delta.PositionMS;
  if Delta.HasProgress and ((PositionMS < 0) or (Delta.DurationMS < 0) or
     (PositionMS > Int64(365) * 24 * 3600000) or (Delta.DurationMS > Int64(365) * 24 * 3600000)) then
    raise EArgumentException.Create('Invalid queued playback progress');
  if Delta.HasProgress and (Delta.DurationMS > 0) then PositionMS := Min(PositionMS, Delta.DurationMS);
  if Delta.Completed then PositionMS := 0;
  var WatchedWins := Delta.HasWatched and (not Delta.HasProgress or not Delta.ProgressWins);
  Query.BindText(1, Delta.ProfileID); Query.BindText(2, Delta.ItemKey);
  Query.BindInt64(3, Ord(Delta.HasFavorite)); Query.BindInt64(4, Ord(Delta.Favorite));
  Query.BindInt64(5, Ord(Delta.HasWatchlist)); Query.BindInt64(6, Ord(Delta.Watchlist));
  Query.BindInt64(7, Ord(WatchedWins)); Query.BindInt64(8, Ord(Delta.Watched));
  Query.BindInt64(9, Ord(Delta.HasProgress)); Query.BindInt64(10, PositionMS);
  Query.BindInt64(11, Delta.DurationMS); Query.BindInt64(12, DateTimeToUnix(Now, False));
  Query.BindInt64(13, Ord(Delta.Completed));
end;

procedure TLibraryDatabase.ApplyStateBatch(const Deltas: TArray<TLibraryStateDelta>;
  const RecoveryReceipt: string);
begin
  if (Length(Deltas) = 0) or (Length(Deltas) > 128) or
     ((RecoveryReceipt <> '') and ((Length(RecoveryReceipt) <> 32) or
       not ValidProfile(RecoveryReceipt))) then
    raise EArgumentException.Create('Invalid state recovery batch');
  FConnection.BeginWrite;
  try
    // A crash after COMMIT but before deleting the encrypted journal must not
    // replay it over newer changes accepted during a later successful session.
    if (RecoveryReceipt <> '') and
       (FConnection.ScalarText(LibraryRecoveryReceiptReadSQL) = RecoveryReceipt) then
    begin FConnection.Commit; Exit; end;
    var Query := FConnection.Prepare(LibraryApplyStateSQL);
    try
      for var Delta in Deltas do
      begin
        EnsureProfile(Delta.ProfileID);
        EnsureState(FConnection, Delta.ProfileID, Delta.ItemKey);
        BindStateDelta(Query, Delta); Query.Execute; Query.Reset;
      end;
    finally Query.Free; end;
    if RecoveryReceipt <> '' then
    begin
      var ReceiptQuery := FConnection.Prepare(LibraryRecoveryReceiptWriteSQL);
      try ReceiptQuery.BindText(1, RecoveryReceipt); ReceiptQuery.Execute;
      finally ReceiptQuery.Free; end;
    end;
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

procedure TLibraryDatabase.SaveProgress(const ProfileID, ItemKey: string;
  PositionMS, DurationMS: Int64; Completed: Boolean);
begin
  EnsureProfile(ProfileID);
  if (PositionMS < 0) or (DurationMS < 0) or (PositionMS > Int64(365) * 24 * 3600000) or
     (DurationMS > Int64(365) * 24 * 3600000) then
    raise EArgumentException.Create('Invalid playback progress');
  if (DurationMS > 0) and (PositionMS > DurationMS) then PositionMS := DurationMS;
  if Completed then PositionMS := 0;
  FConnection.BeginWrite;
  try
    EnsureState(FConnection, ProfileID, ItemKey);
    var Query := FConnection.Prepare('UPDATE user_state SET position_ms=?3,duration_ms=?4,last_played=?5,watched=?6 WHERE profile_id=?1 AND item_key=?2');
    try
      Query.BindText(1, ProfileID); Query.BindText(2, ItemKey); Query.BindInt64(3, PositionMS);
      Query.BindInt64(4, DurationMS); Query.BindInt64(5, DateTimeToUnix(Now, False)); Query.BindInt64(6, Ord(Completed)); Query.Execute;
    finally Query.Free; end;
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

procedure TLibraryDatabase.ImportHistoryOrder(const ProfileID: string; const Keys: TArray<string>);
begin
  EnsureProfile(ProfileID);
  if Length(Keys)>256 then raise EArgumentException.Create('Legacy history exceeds bounds');
  var Marker := 'legacy_recent_order_v1:' + ProfileID;
  if GetMeta(Marker)<>'' then Exit;
  FConnection.BeginWrite;
  try
    if GetMeta(Marker)='' then
    begin
      var Insert := FConnection.Prepare(LibraryLegacyHistoryInsertSQL);
      try
        for var I:=0 to High(Keys) do
        begin
          var Key := LowerCase(Trim(Keys[I])); if not ValidLibraryKey(Key) then Continue;
          Insert.BindText(1, ProfileID); Insert.BindText(2, Key); Insert.BindInt64(3, I+1);
          Insert.Execute; Insert.Reset;
        end;
      finally Insert.Free; end;
      // The original INI list has order but no timestamps. Preserve that
      // distinction and never resurrect a removed row on subsequent loads.
      SetMeta(Marker, 'imported-order-only');
    end;
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

procedure TLibraryDatabase.MapLegacyHistoryBatch(const LegacyKeys, ItemKeys: TArray<string>);
begin
  if (Length(LegacyKeys)<>Length(ItemKeys)) or (Length(ItemKeys)>512) then
    raise EArgumentException.Create('Invalid legacy history mapping batch');
  var OwnTransaction := not FConnection.InTransaction;
  if OwnTransaction then FConnection.BeginWrite;
  try
    var Map := FConnection.Prepare(LibraryLegacyHistoryMapSQL);
    try
      for var I:=0 to High(ItemKeys) do
      begin
        if not ValidLibraryKey(LegacyKeys[I]) or not ValidLibraryKey(ItemKeys[I]) or
          (LegacyKeys[I]=ItemKeys[I]) then Continue;
        Map.BindText(1, LegacyKeys[I]); Map.BindText(2, ItemKeys[I]); Map.Execute; Map.Reset;
      end;
    finally Map.Free; end;
    if OwnTransaction then FConnection.Commit;
  except if OwnTransaction then FConnection.Rollback; raise; end;
end;

procedure TLibraryDatabase.MapLegacyHistory(const LegacyKey, ItemKey: string);
begin MapLegacyHistoryBatch([LegacyKey], [ItemKey]); end;

procedure TLibraryDatabase.RecordView(const ProfileID, ItemKey: string);
begin
  EnsureProfile(ProfileID);
  if not ValidLibraryKey(ItemKey) then raise EArgumentException.Create('Invalid viewed item identity');
  FConnection.SetTimeLimitMS(1000);
  FConnection.BeginWrite;
  try
    var Query := FConnection.Prepare(LibraryRecordViewSQL);
    try
      Query.BindText(1, ProfileID); Query.BindText(2, ItemKey);
      Query.BindInt64(3, DateTimeToUnix(Now, False)); Query.Execute;
    finally Query.Free; end;
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

function TLibraryDatabase.AddBookmark(const ProfileID, ItemKey: string;
  PositionMS: Int64; const LabelText: string): Int64;
begin
  EnsureProfile(ProfileID);
  if not ValidLibraryKey(ItemKey) or (PositionMS < 0) or
     (PositionMS > Int64(365) * 24 * 3600000) or (Length(LabelText) > 256) then
    raise EArgumentException.Create('Invalid bookmark');
  FConnection.BeginWrite;
  try
    var Count := FConnection.Prepare('SELECT COUNT(*) FROM bookmarks WHERE profile_id=?1 AND item_key=?2');
    try
      Count.BindText(1, ProfileID); Count.BindText(2, ItemKey);
      if Count.Step and (Count.ColumnInt64(0) >= 200) then raise EArgumentException.Create('Bookmark limit reached');
    finally Count.Free; end;
    var Query := FConnection.Prepare('INSERT INTO bookmarks(profile_id,item_key,position_ms,label) VALUES(?1,?2,?3,?4)');
    try Query.BindText(1, ProfileID); Query.BindText(2, ItemKey); Query.BindInt64(3, PositionMS); Query.BindText(4, LabelText); Query.Execute; finally Query.Free; end;
    Result := FConnection.ScalarInt64('SELECT last_insert_rowid()');
    FConnection.Commit;
  except FConnection.Rollback; raise; end;
end;

function TLibraryDatabase.Bookmarks(const ProfileID, ItemKey: string): TArray<TLibraryBookmark>;
begin
  EnsureProfile(ProfileID);
  var Query := FConnection.Prepare('SELECT bookmark_id,position_ms,label FROM bookmarks WHERE profile_id=?1 AND item_key=?2 ORDER BY position_ms,bookmark_id LIMIT 200');
  var Rows := TList<TLibraryBookmark>.Create;
  try
    Query.BindText(1, ProfileID); Query.BindText(2, ItemKey);
    while Query.Step do
    begin
      var Row: TLibraryBookmark; Row.ID := Query.ColumnInt64(0); Row.PositionMS := Query.ColumnInt64(1); Row.LabelText := Query.ColumnText(2); Rows.Add(Row);
    end;
    Result := Rows.ToArray;
  finally Rows.Free; Query.Free; end;
end;

procedure TLibraryDatabase.DeleteBookmark(const ProfileID: string; BookmarkID: Int64);
begin
  EnsureProfile(ProfileID);
  var Query := FConnection.Prepare('DELETE FROM bookmarks WHERE profile_id=?1 AND bookmark_id=?2');
  try Query.BindText(1, ProfileID); Query.BindInt64(2, BookmarkID); Query.Execute; finally Query.Free; end;
end;

procedure TLibraryDatabase.SaveTrackPreferences(const ProfileID, ItemKey: string; const Value: TLibraryTrackPreferences);
begin
  EnsureProfile(ProfileID);
  if not ValidLibraryKey(ItemKey) or (Length(Value.AudioLanguage) > 32) or (Length(Value.SubtitleLanguage) > 32) then
    raise EArgumentException.Create('Invalid track preferences');
  var Query := FConnection.Prepare('INSERT INTO track_preferences(profile_id,item_key,audio_language,subtitle_language,audio_track,subtitle_track,subtitles_disabled) VALUES(?1,?2,?3,?4,?5,?6,?7) ON CONFLICT(profile_id,item_key) DO UPDATE SET audio_language=excluded.audio_language,subtitle_language=excluded.subtitle_language,audio_track=excluded.audio_track,subtitle_track=excluded.subtitle_track,subtitles_disabled=excluded.subtitles_disabled');
  try
    Query.BindText(1, ProfileID); Query.BindText(2, ItemKey); Query.BindText(3, Value.AudioLanguage);
    Query.BindText(4, Value.SubtitleLanguage); Query.BindInt64(5, Value.AudioTrack);
    Query.BindInt64(6, Value.SubtitleTrack); Query.BindInt64(7, Ord(Value.SubtitlesDisabled)); Query.Execute;
  finally Query.Free; end;
end;

function TLibraryDatabase.TrackPreferences(const ProfileID, ItemKey: string): TLibraryTrackPreferences;
begin
  EnsureProfile(ProfileID);
  Result := Default(TLibraryTrackPreferences); Result.AudioTrack := -1; Result.SubtitleTrack := -1;
  var Query := FConnection.Prepare('SELECT audio_language,subtitle_language,audio_track,subtitle_track,subtitles_disabled FROM track_preferences WHERE profile_id=?1 AND item_key=?2');
  try
    Query.BindText(1, ProfileID); Query.BindText(2, ItemKey);
    if Query.Step then
    begin
      Result.AudioLanguage := Query.ColumnText(0); Result.SubtitleLanguage := Query.ColumnText(1);
      Result.AudioTrack := Query.ColumnInt64(2); Result.SubtitleTrack := Query.ColumnInt64(3);
      Result.SubtitlesDisabled := Query.ColumnInt64(4) <> 0;
    end;
  finally Query.Free; end;
end;

function TLibraryDatabase.NextEpisode(const ProfileID, SeriesKey: string;
  Season, Episode: Integer; out Entry: TLibraryEntry): Boolean;
begin
  Result := False; Entry := Default(TLibraryEntry); EnsureProfile(ProfileID);
  if not ValidLibraryKey(SeriesKey) then Exit;
  var Query := FConnection.Prepare(LibrarySelectSQL + LibraryNextEpisodeSQL);
  try
    Query.BindText(1, ProfileID); Query.BindText(2, SeriesKey); Query.BindInt64(3, Season); Query.BindInt64(4, Episode);
    Result := Query.Step; if Result then Entry := ReadEntry(Query);
  finally Query.Free; end;
end;

function TLibraryDatabase.Alternatives(const Entry: TLibraryEntry;
  const Scopes: TArray<string>; VerifiedOnly: Boolean): TArray<TLibraryEntry>;
begin
  Result := nil;
  if (Length(Scopes) = 0) or (Length(Scopes) > 64) then Exit;
  var Confidence: Integer; var Key := CanonicalContentKey(Entry, Confidence);
  if (Key = '') or (VerifiedOnly and (Confidence < 2)) then Exit;
  var ScopeSQL := '';
  for var I := 0 to High(Scopes) do
  begin
    if not ValidLibraryKey(Scopes[I]) then raise EArgumentException.Create('Invalid alternate-source scope');
    if I > 0 then ScopeSQL := ScopeSQL + ',';
    ScopeSQL := ScopeSQL + '?' + IntToStr(I + 4);
  end;
  var Query := FConnection.Prepare(LibrarySelectSQL +
    'FROM items i LEFT JOIN user_state u ON 0 WHERE i.canonical_key=?1 AND i.item_key<>?2 AND i.missing=0 AND i.confidence>=?3 AND i.source_key IN (' + ScopeSQL + ') ORDER BY i.confidence DESC,i.item_key LIMIT 32');
  var Rows := TList<TLibraryEntry>.Create;
  try
    Query.BindText(1, Key); Query.BindText(2, Entry.ItemKey);
    if VerifiedOnly then Query.BindInt64(3, 2) else Query.BindInt64(3, 1);
    for var I := 0 to High(Scopes) do Query.BindText(I + 4, Scopes[I]);
    while Query.Step do Rows.Add(ReadEntry(Query));
    Result := Rows.ToArray;
  finally Rows.Free; Query.Free; end;
end;

function TLibraryDatabase.IntegrityCheck: Boolean;
begin
  FConnection.SetTimeLimitMS(120000);
  Result := FConnection.ScalarText('PRAGMA quick_check(1)') = 'ok';
end;

initialization
  // Only a tiny synchronization object is eager; no DLL or database opens here.
  CapabilityLock := TCriticalSection.Create;
  LibraryPathLock := TCriticalSection.Create;
finalization
  // Retain this process-lifetime lock until the OS tears down all workers.
end.
