unit IPTVEPGStore;

interface

uses System.SysUtils, System.Classes, ProgrammeGuide, IPTVLibraryDB, IPTVSQLite;

type
  TEPGStore = class
  private
    FDatabase:TLibraryDatabase;
    FCancel:TFunc<Boolean>;
    procedure Initialize;
    procedure Validate(const Scope,GuideKey:string);
    procedure DeleteGeneration(const Scope,GuideKey,Generation:string);
    function Import(const Scope,GuideKey:string; Input:TStream; const FileName:string;
      Priority:Integer):Integer;
  public
    constructor Create(const Cancel:TFunc<Boolean> = nil; const FileName:string = '');
    destructor Destroy; override;
    function ImportXMLTV(const Scope,GuideKey:string; Input:TStream; Priority:Integer = 100):Integer;
    function ImportXMLTVFile(const Scope,GuideKey,FileName:string; Priority:Integer = 100):Integer;
    procedure StoreChannel(const Scope,GuideKey,ChannelID:string;
      const Items:TArray<TProgramme>; Priority:Integer = 0);
    function Query(const Scope,ChannelID:string; FromUTC,ToUTC:Int64;
      Limit:Integer = 1000):TArray<TProgramme>;
    procedure SetMapping(const Scope,ChannelID,GuideKey,GuideChannel:string; ShiftMinutes:Integer);
    procedure ClearMapping(const Scope,ChannelID:string);
  end;

implementation

uses System.DateUtils, System.RegularExpressions, System.Generics.Collections,
  System.Generics.Defaults, System.Math;

constructor TEPGStore.Create(const Cancel:TFunc<Boolean>; const FileName:string);
begin
  inherited Create; FCancel := Cancel;
  FDatabase := TLibraryDatabase.Create(Cancel,FileName);
  Initialize;
end;

destructor TEPGStore.Destroy;
begin FDatabase.Free; inherited; end;

procedure TEPGStore.Initialize;
begin
  var DB := FDatabase.Connection;
  if DB.ScalarInt64('SELECT count(*) FROM sqlite_master WHERE type=''table'' AND name=''epg_schema''')>0 then
    if DB.ScalarInt64('SELECT version FROM epg_schema LIMIT 1')<>1 then
      raise EConvertError.Create('Unsupported guide database version.');
  DB.BeginWrite;
  try
  // Own metadata only; the library schema owns PRAGMA user_version.
  FDatabase.Connection.Exec('CREATE TABLE IF NOT EXISTS epg_schema(version INTEGER NOT NULL CHECK(version=1));'+
    'INSERT INTO epg_schema(version) SELECT 1 WHERE NOT EXISTS(SELECT 1 FROM epg_schema);'+
    'CREATE TABLE IF NOT EXISTS epg_feeds(scope TEXT NOT NULL,feed TEXT NOT NULL,'+
    'active_generation TEXT NOT NULL DEFAULT '''',pending_generation TEXT NOT NULL DEFAULT '''','+
    'priority INTEGER NOT NULL DEFAULT 100,updated_utc INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(scope,feed));'+
    'CREATE TABLE IF NOT EXISTS epg_programmes(scope TEXT NOT NULL,feed TEXT NOT NULL,generation TEXT NOT NULL,'+
    'channel TEXT NOT NULL,start_utc INTEGER NOT NULL,end_utc INTEGER NOT NULL,title TEXT NOT NULL,'+
    'description TEXT NOT NULL,category TEXT NOT NULL,episode_id TEXT NOT NULL,episode_system TEXT NOT NULL,'+
    'PRIMARY KEY(scope,feed,generation,channel,start_utc));'+
    'CREATE INDEX IF NOT EXISTS epg_channel_time ON epg_programmes(scope,channel,start_utc,end_utc);'+
    'CREATE TABLE IF NOT EXISTS epg_mappings(scope TEXT NOT NULL,channel TEXT NOT NULL,feed TEXT NOT NULL,'+
    'epg_channel TEXT NOT NULL,shift_minutes INTEGER NOT NULL,PRIMARY KEY(scope,channel));');
  if FDatabase.Connection.ScalarInt64('SELECT version FROM epg_schema LIMIT 1')<>1 then
    raise EConvertError.Create('Unsupported guide database version.');
    DB.Commit;
  except DB.Rollback; raise; end;
end;

procedure TEPGStore.Validate(const Scope,GuideKey:string);
begin
  if not TRegEx.IsMatch(Scope,'^[0-9a-fA-F]{64}$') or
    not TRegEx.IsMatch(GuideKey,'^[A-Za-z0-9_.:-]{1,128}$') then
    raise EArgumentException.Create('An opaque source key and guide key are required.');
end;

procedure TEPGStore.DeleteGeneration(const Scope,GuideKey,Generation:string);
var S:TSQLiteStatement;
begin
  S := FDatabase.Connection.Prepare('DELETE FROM epg_programmes WHERE scope=? AND feed=? AND generation=?');
  try S.BindText(1,Scope); S.BindText(2,GuideKey); S.BindText(3,Generation); S.Execute;
  finally S.Free; end;
end;

function TEPGStore.Import(const Scope,GuideKey:string; Input:TStream; const FileName:string;
  Priority:Integer):Integer;
var Generation:string; DB:TSQLiteConnection; Insert:TSQLiteStatement; Count,Pending:Integer; Published:Boolean;
  Consume:TProc<string,TProgramme>;
begin
  Consume := procedure(Channel:string; Item:TProgramme)
  begin
    if Assigned(FCancel) and FCancel() then raise EAbort.Create('Guide import cancelled.');
    if (Length(Channel)>512) or (Channel='') then Exit;
    if not DB.InTransaction then DB.BeginWrite;
    Insert.Reset; Insert.BindText(1,Scope); Insert.BindText(2,GuideKey);
    Insert.BindText(3,Generation); Insert.BindText(4,Channel);
    Insert.BindInt64(5,DateTimeToUnix(Item.StartUTC,True));
    Insert.BindInt64(6,DateTimeToUnix(Item.EndUTC,True));
    Insert.BindText(7,Copy(Item.Title,1,4096)); Insert.BindText(8,Copy(Item.Description,1,16384));
    Insert.BindText(9,Copy(Item.Category,1,1024)); Insert.BindText(10,Copy(Item.EpisodeID,1,1024));
    Insert.BindText(11,Copy(Item.EpisodeSystem,1,128)); Insert.Execute;
    Inc(Count); Inc(Pending);
    if Pending>=500 then begin DB.Commit; Pending := 0; end;
  end;
  Validate(Scope,GuideKey); Generation := TGUID.NewGuid.ToString;
  DB := FDatabase.Connection; Count := 0; Pending := 0; Insert := nil; Published := False;
  DB.SetTimeLimitMS(0); // bounded stream and cancellation govern long imports
  try
    var S := DB.Prepare('INSERT INTO epg_feeds(scope,feed,pending_generation) VALUES(?,?,?) '+
      'ON CONFLICT(scope,feed) DO UPDATE SET pending_generation=excluded.pending_generation');
    try S.BindText(1,Scope); S.BindText(2,GuideKey); S.BindText(3,Generation); S.Execute;
    finally S.Free; end;
    Insert := DB.Prepare('INSERT OR REPLACE INTO epg_programmes(scope,feed,generation,channel,start_utc,end_utc,'+
      'title,description,category,episode_id,episode_system) VALUES(?,?,?,?,?,?,?,?,?,?,?)');
    try
      if FileName<>'' then ReadXMLTVFile(FileName,Consume,FCancel)
      else ReadXMLTVStream(Input,Consume,FCancel);
      if DB.InTransaction then DB.Commit;
      if Assigned(FCancel) and FCancel() then raise EAbort.Create('Guide import cancelled.');
      DB.BeginWrite;
      S := DB.Prepare('UPDATE epg_feeds SET active_generation=?,pending_generation='''',priority=?,updated_utc=? '+
        'WHERE scope=? AND feed=? AND pending_generation=?');
      try
        S.BindText(1,Generation); S.BindInt64(2,EnsureRange(Priority,0,1000));
        S.BindInt64(3,DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True));
        S.BindText(4,Scope); S.BindText(5,GuideKey); S.BindText(6,Generation); S.Execute;
        if DB.Changes<>1 then raise EAbort.Create('A newer guide import replaced this request.');
      finally S.Free; end;
      DB.Commit; Published := True;
      // Remove only obsolete committed generations, never a concurrent staged
      // generation. Publication remains atomic even if cleanup is interrupted.
      S := DB.Prepare('DELETE FROM epg_programmes WHERE scope=? AND feed=? AND generation NOT IN '+
        '(SELECT active_generation FROM epg_feeds WHERE scope=? AND feed=? UNION ALL '+
        'SELECT pending_generation FROM epg_feeds WHERE scope=? AND feed=?)');
      try
        for var PairIndex := 0 to 2 do
        begin S.BindText(PairIndex*2+1,Scope); S.BindText(PairIndex*2+2,GuideKey); end;
        try S.Execute; except end;
      finally S.Free; end;
      Result := Count;
    except
      if DB.InTransaction then DB.Rollback;
      // Cancelled connections deliberately reject further work. Orphan staged
      // rows stay invisible and the next completed import removes them.
      if not Published and (not Assigned(FCancel) or not FCancel()) then
        try DeleteGeneration(Scope,GuideKey,Generation); except end;
      raise;
    end;
  finally Consume := nil; Insert.Free; DB.SetTimeLimitMS(15000); end;
end;

function TEPGStore.ImportXMLTV(const Scope,GuideKey:string; Input:TStream; Priority:Integer):Integer;
begin Result := Import(Scope,GuideKey,Input,'',Priority); end;

function TEPGStore.ImportXMLTVFile(const Scope,GuideKey,FileName:string; Priority:Integer):Integer;
begin Result := Import(Scope,GuideKey,nil,FileName,Priority); end;

procedure TEPGStore.StoreChannel(const Scope,GuideKey,ChannelID:string;
  const Items:TArray<TProgramme>; Priority:Integer);
var DB:TSQLiteConnection; S:TSQLiteStatement; Generation:string;
begin
  Validate(Scope,GuideKey);
  if (ChannelID='') or (Length(ChannelID)>512) or (Length(Items)>20000) then
    raise EArgumentException.Create('Invalid guide channel snapshot.');
  DB := FDatabase.Connection; DB.SetTimeLimitMS(15000); DB.BeginWrite;
  try
    S := DB.Prepare('SELECT active_generation FROM epg_feeds WHERE scope=? AND feed=?');
    try
      S.BindText(1,Scope); S.BindText(2,GuideKey);
      Generation := ''; if S.Step then Generation := S.ColumnText(0);
    finally S.Free; end;
    if Generation='' then Generation := TGUID.NewGuid.ToString;
    S := DB.Prepare('INSERT INTO epg_feeds(scope,feed,active_generation,priority,updated_utc) VALUES(?,?,?,?,?) '+
      'ON CONFLICT(scope,feed) DO UPDATE SET active_generation=excluded.active_generation,'+
      'priority=excluded.priority,updated_utc=excluded.updated_utc');
    try
      S.BindText(1,Scope); S.BindText(2,GuideKey); S.BindText(3,Generation);
      S.BindInt64(4,EnsureRange(Priority,0,1000));
      S.BindInt64(5,DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True)); S.Execute;
    finally S.Free; end;
    S := DB.Prepare('DELETE FROM epg_programmes WHERE scope=? AND feed=? AND generation=? AND channel=?');
    try S.BindText(1,Scope); S.BindText(2,GuideKey); S.BindText(3,Generation); S.BindText(4,ChannelID); S.Execute;
    finally S.Free; end;
    S := DB.Prepare('INSERT OR REPLACE INTO epg_programmes(scope,feed,generation,channel,start_utc,end_utc,'+
      'title,description,category,episode_id,episode_system) VALUES(?,?,?,?,?,?,?,?,?,?,?)');
    try
      for var Item in Items do
      begin
        if (Item.Title='') or (Item.EndUTC<=Item.StartUTC) then Continue;
        S.Reset; S.BindText(1,Scope); S.BindText(2,GuideKey); S.BindText(3,Generation); S.BindText(4,ChannelID);
        S.BindInt64(5,DateTimeToUnix(Item.StartUTC,True)); S.BindInt64(6,DateTimeToUnix(Item.EndUTC,True));
        S.BindText(7,Copy(Item.Title,1,4096)); S.BindText(8,Copy(Item.Description,1,16384));
        S.BindText(9,Copy(Item.Category,1,1024)); S.BindText(10,Copy(Item.EpisodeID,1,1024));
        S.BindText(11,Copy(Item.EpisodeSystem,1,128)); S.Execute;
      end;
    finally S.Free; end;
    DB.Commit;
  except DB.Rollback; raise; end;
end;

function TEPGStore.Query(const Scope,ChannelID:string; FromUTC,ToUTC:Int64; Limit:Integer):TArray<TProgramme>;
var S:TSQLiteStatement; Guide,Channel,SQL:string; Shift:Int64;
  Entries:TList<TProgramme>; Item:TProgramme; LimitIndex:Integer;
begin
  Result := nil; Validate(Scope,'query');
  FDatabase.Connection.SetTimeLimitMS(3000);
  if (ChannelID='') or (Length(ChannelID)>512) or (FromUTC<0) or (ToUTC<=FromUTC) or
    (ToUTC>253402300799) or (ToUTC-FromUTC>93*Int64(86400)) then Exit;
  Limit := EnsureRange(Limit,1,1000); Guide := ''; Channel := ChannelID; Shift := 0;
  S := FDatabase.Connection.Prepare('SELECT feed,epg_channel,shift_minutes FROM epg_mappings WHERE scope=? AND channel=?');
  try
    S.BindText(1,Scope); S.BindText(2,ChannelID);
    if S.Step then begin Guide := S.ColumnText(0); Channel := S.ColumnText(1); Shift := S.ColumnInt64(2)*60; end;
  finally S.Free; end;
  // Choose one active feed per start time inside SQLite. LIMIT is applied
  // before materializing descriptions, so memory follows the requested page.
  // The full description stays in storage; window views cap it at 4096 chars.
  SQL := 'SELECT p.start_utc,p.end_utc,p.title,substr(p.description,1,4096),p.category,p.episode_id,p.episode_system '+
    'FROM epg_programmes p JOIN epg_feeds f ON f.scope=p.scope AND f.feed=p.feed '+
    'AND f.active_generation=p.generation WHERE p.scope=?1 AND p.channel=?2 '+
    'AND p.end_utc>?3 AND p.start_utc<?4';
  LimitIndex := 5;
  if Guide<>'' then
  begin SQL := SQL+' AND p.feed=?5'; LimitIndex := 6; end
  else SQL := SQL+' AND NOT EXISTS(SELECT 1 FROM epg_programmes b JOIN epg_feeds bf ON '+
    'bf.scope=b.scope AND bf.feed=b.feed AND bf.active_generation=b.generation '+
    'WHERE b.scope=p.scope AND b.channel=p.channel AND b.start_utc=p.start_utc AND b.end_utc>?3 '+
    'AND (bf.priority<f.priority OR (bf.priority=f.priority AND bf.feed<f.feed)))';
  SQL := SQL+' ORDER BY p.start_utc ASC,p.feed ASC LIMIT ?'+IntToStr(LimitIndex);
  Entries := TList<TProgramme>.Create;
  try
    S := FDatabase.Connection.Prepare(SQL);
    try
      S.BindText(1,Scope); S.BindText(2,Channel); S.BindInt64(3,FromUTC-Shift); S.BindInt64(4,ToUTC-Shift);
      if Guide<>'' then S.BindText(5,Guide);
      S.BindInt64(LimitIndex,Limit);
      while S.Step do
      begin
        var Start := S.ColumnInt64(0)+Shift; var Stop := S.ColumnInt64(1)+Shift;
        if (Start<=0) or (Stop<=Start) or (Stop>253402300799) then Continue;
        Item := Default(TProgramme);
        Item.StartUTC := UnixToDateTime(Start,True); Item.EndUTC := UnixToDateTime(Stop,True);
        Item.Title := S.ColumnText(2); Item.Description := S.ColumnText(3); Item.Category := S.ColumnText(4);
        Item.EpisodeID := S.ColumnText(5); Item.EpisodeSystem := S.ColumnText(6); Entries.Add(Item);
      end;
    finally S.Free; end;
    Result := Entries.ToArray;
  finally Entries.Free; end;
end;

procedure TEPGStore.SetMapping(const Scope,ChannelID,GuideKey,GuideChannel:string; ShiftMinutes:Integer);
var S:TSQLiteStatement;
begin
  Validate(Scope,GuideKey);
  FDatabase.Connection.SetTimeLimitMS(3000);
  if (ChannelID='') or (GuideChannel='') or (Length(ChannelID)>512) or (Length(GuideChannel)>512) or
    (Abs(Int64(ShiftMinutes))>1440) then raise EArgumentException.Create('Invalid manual guide mapping.');
  S := FDatabase.Connection.Prepare('INSERT INTO epg_mappings(scope,channel,feed,epg_channel,shift_minutes) '+
    'VALUES(?,?,?,?,?) ON CONFLICT(scope,channel) DO UPDATE SET feed=excluded.feed,'+
    'epg_channel=excluded.epg_channel,shift_minutes=excluded.shift_minutes');
  try
    S.BindText(1,Scope); S.BindText(2,ChannelID); S.BindText(3,GuideKey); S.BindText(4,GuideChannel);
    S.BindInt64(5,ShiftMinutes); S.Execute;
  finally S.Free; end;
end;

procedure TEPGStore.ClearMapping(const Scope,ChannelID:string);
var S:TSQLiteStatement;
begin
  Validate(Scope,'mapping');
  FDatabase.Connection.SetTimeLimitMS(3000);
  S := FDatabase.Connection.Prepare('DELETE FROM epg_mappings WHERE scope=? AND channel=?');
  try S.BindText(1,Scope); S.BindText(2,ChannelID); S.Execute;
  finally S.Free; end;
end;

end.
