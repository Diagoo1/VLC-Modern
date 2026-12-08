unit SeriesPlaybackPolicy;

interface

uses System.SysUtils;

type
  TSeriesSkipRule = record
    IntroStartMS, IntroEndMS, OutroDurationMS, OutroTailMS: Int64;
  end;

function LocalSeriesKey(const Path:string):string;
function ReadSeriesSkipRule(const Key:string):TSeriesSkipRule;
function SaveSeriesSkipRule(const Key:string;const Rule:TSeriesSkipRule):Boolean;
function ValidSeriesSkipRule(const Rule:TSeriesSkipRule;DurationMS:Int64):Boolean;

implementation

uses System.Hash, System.Classes, System.StrUtils, SettingsStore, PlayerPaths, MediaIdentity;

function LocalSeriesKey(const Path:string):string;
begin
  Result:='';
  if (Path='') or Path.Contains('://') then Exit;
  var Parsed:=ParseMediaName(Path);
  if not Parsed.IsEpisode or (Trim(Parsed.Title)='') then Exit;
  // Scope to this indexed/local folder and parsed series title. Identical
  // episode filenames in unrelated libraries never inherit one another's rule.
  Result:='local-'+THashSHA2.GetHashString(NormalizedMediaPath(ExtractFileDir(Path))+#0+LowerCase(Trim(Parsed.Title)));
end;

function ReadSeriesSkipRule(const Key:string):TSeriesSkipRule;
begin
  Result:=Default(TSeriesSkipRule);
  if (Key='') or (Length(Key)>128) then Exit;
  try
    var Store:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
    try
      Result.IntroEndMS:=Store.ReadInt64('SeriesSkip.'+Key,'IntroEndMS',0);
      Result.IntroStartMS:=Store.ReadInt64('SeriesSkip.'+Key,'IntroStartMS',0);
      Result.OutroDurationMS:=Store.ReadInt64('SeriesSkip.'+Key,'OutroDurationMS',0);
      Result.OutroTailMS:=Store.ReadInt64('SeriesSkip.'+Key,'OutroTailMS',0);
      if not ValidSeriesSkipRule(Result,0) then Result:=Default(TSeriesSkipRule);
    finally Store.Free; end;
  except
    // Optional markers cannot prevent opening media when settings storage is
    // unavailable or a saved value has an incompatible registry type.
    Result:=Default(TSeriesSkipRule);
  end;
end;

function ValidSeriesSkipRule(const Rule:TSeriesSkipRule;DurationMS:Int64):Boolean;
begin
  Result:=(Rule.IntroStartMS>=0) and (Rule.IntroStartMS<=Rule.IntroEndMS) and
    (Rule.IntroEndMS>=0) and (Rule.IntroEndMS<=600000) and
    (Rule.OutroDurationMS>=0) and (Rule.OutroDurationMS<=600000) and
    (Rule.OutroTailMS>=0) and (Rule.OutroTailMS<=Rule.OutroDurationMS);
  if Result and (DurationMS>0) then
    Result:=(Rule.IntroEndMS-Rule.IntroStartMS+Rule.OutroDurationMS-Rule.OutroTailMS<DurationMS div 2) and
      (Rule.IntroEndMS<=DurationMS) and (Rule.OutroDurationMS<=DurationMS);
end;

function SaveSeriesSkipRule(const Key:string;const Rule:TSeriesSkipRule):Boolean;
begin
  Result:=False;
  if (Key='') or (Length(Key)>128) or not ValidSeriesSkipRule(Rule,0) then Exit;
  var Store:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
  var Sections:=TStringList.Create;
  try
    var Section:='SeriesSkip.'+Key;
    if (Rule.IntroEndMS=0) and (Rule.OutroDurationMS=0) then
    begin Store.EraseSection(Section); Exit(True); end;
    if not Store.SectionExists(Section) then
    begin
      Store.ReadSections(Sections); var Count:=0;
      for var Name in Sections do if StartsText('SeriesSkip.',Name) then Inc(Count);
      if Count>=512 then Exit;
    end;
    Store.WriteInt64(Section,'IntroEndMS',Rule.IntroEndMS);
    Store.WriteInt64(Section,'IntroStartMS',Rule.IntroStartMS);
    Store.WriteInt64(Section,'OutroDurationMS',Rule.OutroDurationMS);
    Store.WriteInt64(Section,'OutroTailMS',Rule.OutroTailMS);
    Result:=True;
  finally Sections.Free; Store.Free; end;
end;

end.
