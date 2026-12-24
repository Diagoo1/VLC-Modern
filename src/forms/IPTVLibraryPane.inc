{ The history, the downloads and the latest titles as a page of the library.
  It asks for its rows again by itself, so what was just played or fetched is
  there without opening it anew. }

// 1 channels, 2 films, 3 series: the way the sections are numbered.
function KindOfEntry(const Entry: TLibraryEntry): Integer;
begin
  Result := 1;
  if Entry.Radio then Exit;
  if Entry.Kind='Movies / VOD' then Result := 2
  else if (Entry.Kind='Series') or (Entry.Kind='Episode') then Result := 3;
end;

// FR in "FR | Name (2024)"; empty when a title has no such mark.
function TitleTongue(const Title: string): string;
begin
  Result := '';
  var M := TRegEx.Match(Title,'^\s*([A-Z][A-Z0-9+\-]{1,7})\s*[|\x{2503}\x{2502}\x{00A6}]');
  if M.Success then Result := M.Groups[1].Value;
end;

function TongueName(const Mark: string): string;
const
  Known: array[0..27,0..1] of string = (('AR','العربية'),('EN','English'),('FR','Français'),('DE','Deutsch'),
    ('NL','Nederlands'),('TR','Türkçe'),('ES','Español'),('IT','Italiano'),('PT','Português'),('BR','Português (Brasil)'),
    ('PL','Polski'),('GR','Ελληνικά'),('RU','Русский'),('AL','Shqip'),('RO','Română'),('SE','Svenska'),('DK','Dansk'),
    ('NO','Norsk'),('FI','Suomi'),('HU','Magyar'),('CZ','Čeština'),('BG','Български'),('IN','हिन्दी'),('IR','فارسی'),
    ('KU','Kurdî'),('IL','עברית'),('JP','日本語'),('KR','한국어'));
begin
  for var I := 0 to High(Known) do if Known[I,0]=Mark then Exit(Known[I,1]+'  ('+Mark+')');
  Result := Mark;
end;

// The name itself without its marks, and the year when it is told.
function PlainTitle(const Title: string; out Year: string): string;
begin
  Year := '';
  var M := TRegEx.Match(Title,'\b(19[2-9][0-9]|20[0-4][0-9])\b(?!.*\b(19[2-9][0-9]|20[0-4][0-9])\b)');
  if M.Success and (M.Index>3) then Year := M.Value;
  Result := TRegEx.Replace(Title,'^.*[|\x{2503}\x{2502}\x{00A6}]\s*','');
  Result := TRegEx.Replace(Result,'\([^)]*\)|\[[^\]]*\]',' ');
  if Year<>'' then Result := TRegEx.Replace(Result,'[\s\-]+'+Year+'\s*$','');
  Result := Trim(TRegEx.Replace(Result,'\s+',' '));
end;

constructor TLibraryPane.CreatePage(Surface: TIPTVStudioSurface; Tool: Integer);
begin
  inherited Create(Surface);
  FSurface := Surface;
  FHost := Surface.FHost;
  FTool := Tool;
  Inc(FHost.FPageSerial);
  FSerial := FHost.FPageSerial;
  ControlStyle := ControlStyle+[csOpaque];
  TabStop := True;
  FHot := -1;
  FHotFilter := -1;
  FNext := -1;
  FBuffer := TBitmap.Create;
  FKnown := TDictionary<string,TLibraryEntry>.Create;
  FNames := TDictionary<string,string>.Create;
  FMenu := TPopupMenu.Create(Self);
  FGlide.Reset(0);
  FClock := TTimer.Create(Self);
  FClock.Enabled := False;
  FClock.Interval := 10;
  FClock.OnTimer := Glide;
  FFactsTop := -1;
  FPanelTop := -1;
  FHotDrop := -1;
  for var I := 0 to High(FDropMenu) do
  begin
    FDropMenu[I] := TMenuItem.Create(Self);
    FDropArrow[I].Reset(0);
  end;
  Parent := Surface;
  FFind := TEdit.Create(Self);
  FFind.Parent := Self;
  FFind.BorderStyle := bsNone;
  FFind.Color := DP_COLOR_ELEVATED;
  FFind.Font.Name := PlayerUIFont;
  FFind.Font.Size := 9;
  FFind.Font.Color := DP_COLOR_TEXT;
  FFind.TextHint := Translate('Search');
  if PlayerIsArabic then FFind.BiDiMode := bdRightToLeft;
  FFind.OnChange := Typed;
  FTyping := TTimer.Create(Self);
  FTyping.Enabled := False;
  FTyping.Interval := 250;
  FTyping.OnTimer := Search;
  var Place := Surface.MainRect;
  SetBounds(Place.Left,Place.Top,Place.Width,Place.Height);
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 1000;
  FTimer.OnTimer := Beat;
  Reload;
  if not IsQueue and (Mode=lmRecentlyAdded) then FHost.AskLatest;
end;

destructor TLibraryPane.Destroy;
begin
  FNames.Free;
  FKnown.Free;
  FBuffer.Free;
  inherited;
end;

procedure TLibraryPane.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := Params.Style or WS_CLIPCHILDREN;
end;

function TLibraryPane.S(Value: Integer): Integer;
begin
  Result := MulDiv(Value,CurrentPPI,96);
end;

function TLibraryPane.IsQueue: Boolean;
begin
  Result := RailTools[FTool].Code=11;
end;

function TLibraryPane.Mode: TLibraryMode;
begin
  if RailTools[FTool].Code=34 then Result := lmHistory else Result := lmRecentlyAdded;
end;

function TLibraryPane.View: TRect;
begin
  Result := ClientRect;
  Result.Top := IfThen(FPanelTop>=0,S(58),S(100)); // no row of filters over an empty page
end;

procedure TLibraryPane.Beat(Sender: TObject);
begin
  if not FHost.Showing or IsIconic(FHost.Handle) then Exit;
  Inc(FBeats);
  if IsQueue then Reload
  else if ((FBeats mod 5=0) or not FLoaded) and ((FPendingAt=0) or (GetTickCount64>FPendingAt+8000)) then Reload;
  if not IsQueue and (Mode=lmRecentlyAdded) and (FBeats mod 2=0) then AskPictures;
  if (FBeats mod 3=2) and FLoaded and (Length(FRows)=0) and not IsQueue then begin FSuggesting := False; AskSuggestions; end;
end;

procedure TLibraryPane.Reload;
begin
  if IsQueue then begin ReadQueue; Exit; end;
  FPendingAt := GetTickCount64;
  var Host := FHost;
  var Serial := FSerial;
  FHost.QueryCachedLibrary(FHost.SavedLibraryScopes,FSearch,Mode,
    procedure(Answer: TLibraryResult)
    begin
      if Serial<>Host.FPageSerial then Exit;
      TakeRows(Answer,False);
    end,0);
end;

procedure TLibraryPane.ReadMore;
begin
  if IsQueue or (FNext<0) or FReading then Exit;
  FReading := True;
  var Host := FHost;
  var Serial := FSerial;
  FHost.QueryCachedLibrary(FHost.SavedLibraryScopes,FSearch,Mode,
    procedure(Answer: TLibraryResult)
    begin
      if Serial<>Host.FPageSerial then Exit;
      TakeRows(Answer,True);
    end,FNext);
end;

procedure TLibraryPane.TakeRows(const Answer: TLibraryResult; More: Boolean);
begin
  FReading := False;
  FPendingAt := 0;
  if Answer.ErrorText<>'' then
  begin
    if not FLoaded then begin FError := Answer.ErrorText; Invalidate; end;
    Exit;
  end;
  FError := '';
  var Fresh := Answer.Entries;
  if (Mode=lmHistory) and not More and (FSearch='') then Fresh := FHost.WithUnsaved(Fresh);
  var Rows: TArray<TLibraryEntry> := nil;
  var Seen := TDictionary<string,Boolean>.Create;
  try
    if More then
    begin
      Rows := FRows;
      for var Row in FRows do Seen.AddOrSetValue(Row.ItemKey,True);
    end;
    for var Row in Fresh do
      if not Seen.ContainsKey(Row.ItemKey) and FHost.PermitPolicyCategory(Row.SourceKey,Row.CategoryKey) and
         (SourceName(Row.SourceKey)<>'') then
      begin
        Seen.Add(Row.ItemKey,True);
        Rows := Rows+[Row];
      end;
    // What was read further down stays while the first rows are asked again.
    if not More and (FTaken>150) then
      for var Row in FRows do
        if not Seen.ContainsKey(Row.ItemKey) then begin Seen.Add(Row.ItemKey,True); Rows := Rows+[Row]; end;
  finally Seen.Free; end;
  if More or (FTaken<=150) then
  begin
    FNext := -1;
    if Answer.HasMore then FNext := Answer.NextOffset;
    if More then Inc(FTaken,150) else FTaken := 150;
  end;
  FRows := Rows;
  FLoaded := True;
  Arrange;
  if Length(FRows)=0 then AskSuggestions else FillUp;
end;

// What the lists beside the kinds let through.
function TLibraryPane.Fits(const Row: TLibraryEntry): Boolean;
begin
  Result := ((FLeast=0) or (Row.Rating>=FLeast)) and ((FTongue='') or (TitleTongue(Row.Title)=FTongue));
end;

// A choice that leaves little on the page looks further down for more of it.
procedure TLibraryPane.FillUp;
begin
  if IsQueue or ((FLeast=0) and (FTongue='')) or (Length(FItems)>=24) or (FMoreTries>=12) then Exit;
  Inc(FMoreTries);
  if FNext>=0 then ReadMore
  else if (Mode=lmRecentlyAdded) and (FSearch='') then FHost.AskLatestPages(FHost.FLatestPage+1,FHost.FLatestPage+2);
end;

// A server lists a new title first and gives it a picture some minutes later.
procedure TLibraryPane.AskPictures;
begin
  if not FLoaded or FDragging then Exit;
  for var I := 0 to High(FItems) do
  begin
    if (FItems[I].Url<>'') or (FItems[I].Kind=1) then Continue;
    var Card := CardOf(I);
    if (Card.Bottom<View.Top) or (Card.Top>View.Bottom) then Continue;
    if FItems[I].Entry.SourceKey<>FHost.CurrentSourceKey then Continue;
    var Asked: UInt64 := 0;
    if FHost.FPictureAsked.TryGetValue(FItems[I].Entry.ItemKey,Asked) and (GetTickCount64<Asked+300000) then Continue;
    FHost.AskPicture(FItems[I].Entry);
    Exit;
  end;
end;

// While the page is empty it shows titles worth a look instead of nothing.
procedure TLibraryPane.AskSuggestions;
begin
  if (Length(FSuggest)=0) and (FHost.FSuggestedScope=FHost.CurrentSourceKey) and (Length(FHost.FSuggested)>0) then
  begin
    FSuggest := FHost.FSuggested;
    Arrange;
  end;
  if (FSearch<>'') or (Length(FSuggest)>=8) or FSuggesting or (FAsked>8) or (FPendingAt>0) then Exit;
  FSuggesting := True;
  Inc(FAsked);
  FHost.AskLatest;
  var Kind := lmRecentlyAdded;
  if FAsked mod 3=0 then Kind := lmUnwatched;
  if FAsked=8 then Kind := lmSearch;
  FPendingAt := GetTickCount64;
  var Host := FHost;
  var Serial := FSerial;
  FHost.QueryCachedLibrary(FHost.SavedLibraryScopes,'',Kind,
    procedure(Answer: TLibraryResult)
    begin
      if Serial<>Host.FPageSerial then Exit;
      FSuggesting := False;
      FPendingAt := 0;
      var Films: TArray<TLibraryEntry> := nil;
      var Channels: TArray<TLibraryEntry> := nil;
      for var Row in Answer.Entries do
        if (Row.Artwork<>'') and FHost.PermitPolicyCategory(Row.SourceKey,Row.CategoryKey) and (SourceName(Row.SourceKey)<>'') then
          if KindOfEntry(Row)>1 then begin if Length(Films)<24 then Films := Films+[Row]; end
          else if not IsQueue and (Length(Channels)<24) then Channels := Channels+[Row];
      if Length(Films)<4 then Films := Films+Channels;
      if Length(Films)<=Length(FSuggest) then Exit;
      FSuggest := Films;
      FHost.FSuggested := Films;
      FHost.FSuggestedScope := FHost.CurrentSourceKey;
      Arrange;
    end,0);
end;

// Empty when the source is not one of the saved ones any more.
function TLibraryPane.SourceName(const Scope: string): string;
begin
  if FNames.TryGetValue(Scope,Result) then Exit;
  var ID: string;
  if not FHost.LibraryProfileInfo(Scope,ID,Result) then Result := '';
  FNames.Add(Scope,Result);
end;

procedure TLibraryPane.ReadQueue;
begin
  if not Assigned(FHost.FOfflineQueue) then begin FLoaded := True; Arrange; Exit; end;
  FJobs := FHost.FOfflineQueue.Snapshot;
  var Unknown: TArray<TQueueStatus> := nil;
  for var Job in FJobs do if not FKnown.ContainsKey(Job.ID) then Unknown := Unknown+[Job];
  FLoaded := FLoaded or (Length(Unknown)=0);
  Arrange;
  if FLoaded and (Length(FJobs)=0) and (FBeats mod 3=0) then begin FSuggesting := False; AskSuggestions; end;
  if (Length(Unknown)=0) or FReading then Exit;
  FReading := True;
  var Host := FHost;
  var Serial := FSerial;
  var Alive := FHost.FLogoWindowAlive;
  FHost.FindQueued(Unknown,
    procedure(Found: TArray<TLibraryEntry>)
    begin
      if not Alive() or (Serial<>Host.FPageSerial) then Exit;
      FReading := False;
      for var I := 0 to High(Found) do FKnown.AddOrSetValue(Unknown[I].ID,Found[I]);
      FLoaded := True;
      Arrange;
    end);
end;

function SizeWords(Bytes: Int64): string;
begin
  if Bytes>=1024*1024*1024 then Result := FormatFloat('0.0',Bytes/(1024*1024*1024),TFormatSettings.Invariant)+' GB'
  else if Bytes>=1024*1024 then Result := FormatFloat('0.0',Bytes/(1024*1024),TFormatSettings.Invariant)+' MB'
  else Result := IntToStr(Bytes div 1024)+' KB';
end;

function QueueWords(const Job: TQueueStatus): string;
begin
  if Job.DetailCode='hls-approved-media-tools-required' then
    Exit(IPTVText('Approved media tools required','يتطلب أدوات وسائط معتمدة'));
  Result := Translate(OfflineStateLabel(Job.State));
  if Job.LastResult=odUnsupported then
    Exit(Result+'  ·  '+IPTVText('Unsupported stream layout','صيغة البث غير مدعومة للتنزيل'));
  if Job.State=oqComplete then
  begin
    if Job.BytesDone>0 then Result := Result+'  ·  '+SizeWords(Job.BytesDone);
    Exit;
  end;
  if Job.TotalBytes>0 then Result := Result+'  ·  '+IntToStr(Min(Int64(100),(Job.BytesDone*100) div Job.TotalBytes))+'%'
  else if Job.TotalSegments>0 then Result := Result+Format('  ·  %d/%d',[Job.SegmentsDone,Job.TotalSegments])
  else if (Job.BytesDone>0) and (Job.State<>oqCancelled) then Result := Result+'  ·  '+SizeWords(Job.BytesDone);
  if (Job.State=oqRunning) and (Job.BytesPerSecond>0) then Result := Result+'  ·  '+SizeWords(Job.BytesPerSecond)+'/s';
end;

// The rows as cards, under the day they belong to.
procedure TLibraryPane.Arrange;

  procedure Add(const Entry: TLibraryEntry; Job: Integer; const Head: string);
  begin
    var Item := Default(TItem);
    Item.Entry := Entry;
    Item.Job := Job;
    Item.Head := Head;
    Item.Kind := KindOfEntry(Entry);
    Item.Name := Entry.Title;
    Item.Url := Entry.Artwork;
    if (Item.Url='') and (Length(Entry.ArtworkCandidates)>0) then Item.Url := Entry.ArtworkCandidates[0];
    Item.Glyph := LibraryKindGlyph(Entry);
    if Job>=0 then
    begin
      if Entry.ItemKey='' then
      begin
        Item.Name := IPTVText('Saved download — source or access unavailable','تنزيل محفوظ — المصدر أو الإذن غير متاح');
        Item.Glyph := ugDownload;
      end;
      Item.Meta := QueueWords(FJobs[Job]);
      Item.Done := -1;
      if FJobs[Job].State in [oqQueued,oqRunning,oqPaused,oqFailed] then
      begin
        if FJobs[Job].State=oqRunning then Item.Done := 0;
        if FJobs[Job].TotalBytes>0 then Item.Done := FJobs[Job].BytesDone/FJobs[Job].TotalBytes
        else if FJobs[Job].TotalSegments>0 then Item.Done := FJobs[Job].SegmentsDone/FJobs[Job].TotalSegments;
        Item.Done := EnsureRange(Item.Done,-1.0,1.0);
      end;
    end
    else
    begin
      if Item.Kind=1 then Item.Meta := Trim(Entry.Group)
      else
      begin
        Item.Meta := Translate(IfThen(Item.Kind=2,'Movie','Series'));
        if (Mode<>lmHistory) and (Entry.Rating>0) then
          Item.Meta := Item.Meta+'  ·  '+FormatFloat('0.0',Entry.Rating,TFormatSettings.Invariant);
      end;
      if Entry.SourceKey<>FHost.CurrentSourceKey then
        Item.Meta := Item.Meta+IfThen(Item.Meta<>'','  ·  ','')+SourceName(Entry.SourceKey);
      Item.Done := -1;
      if (Entry.DurationMS>0) and (Entry.PositionMS>0) then
        Item.Done := EnsureRange(Entry.PositionMS/Entry.DurationMS,0.0,1.0);
    end;
    FItems := FItems+[Item];
  end;

  // Active 1, done 2, stopped 3.
  function QueueKind(State: TQueueState): Integer;
  begin
    case State of
      oqQueued,oqRunning,oqPaused: Result := 1;
      oqComplete: Result := 2;
    else Result := 3;
    end;
  end;

  procedure Fact(Glyph: TUiGlyph; const Words: string; Value: Int64; const Text: string = '');
  begin
    var Part: TFact;
    Part.Glyph := Glyph;
    Part.Words := Words;
    Part.Value := Text;
    if Text='' then Part.Value := FormatFloat('#,##0',Value,TFormatSettings.Invariant);
    FFacts := FFacts+[Part];
  end;

  procedure Titles(const Rows: TArray<TLibraryEntry>; Suggested: Boolean);
  begin
    for var Row in Rows do
    begin
      if (FFilter>0) and (KindOfEntry(Row)<>FFilter) then Continue;
      if not Suggested and not Fits(Row) then Continue;
      var Moment := Row.AddedUTC;
      if Suggested then Moment := 0
      else if Mode=lmHistory then
      begin
        Moment := Row.LastPlayedUTC;
        for var Late in FHost.FHomeUnsaved do if Late.ItemKey=Row.ItemKey then Moment := DateTimeToUnix(Now,False);
      end;
      var Head := '';
      var Clock := '';
      if Suggested then Head := Translate(IfThen(IsQueue,'Suggestions, not downloaded','Suggested'))
      else if Moment>0 then
      begin
        var Day := UnixToDateTime(Moment,False);
        if Trunc(Day)>=Date then Head := Translate('Today')
        else if Trunc(Day)=Date-1 then Head := Translate('Yesterday')
        else if Trunc(Day)>Date-7 then Head := Translate('This week')
        else if Trunc(Day)>Date-30 then Head := Translate('This month')
        else Head := Translate('Earlier');
        if (Mode=lmHistory) and (Trunc(Day)>=Date-1) then Clock := FormatDateTime('hh:nn',Day)
        else if (Mode=lmHistory) or (FSort<>0) then Clock := FormatDateTime('ddddd',Day);
      end
      else Head := Translate('Earlier');
      if not Suggested and ((FSort=2) or ((FSort=1) and (Mode<>lmHistory))) then Head := '';
      Add(Row,-1,Head);
      FItems[High(FItems)].Moment := Moment;
      if Clock<>'' then FItems[High(FItems)].Meta := FItems[High(FItems)].Meta+
        IfThen(FItems[High(FItems)].Meta<>'','  ·  ','')+Clock;
    end;
  end;

begin
  var Stamp := '';
  FItems := nil;
  FFacts := nil;
  FillChar(FAmount,SizeOf(FAmount),0);
  var Empty := FLoaded and (FSearch='') and (Length(FRows)+Length(FJobs)=0);
  if IsQueue and not Empty then
    for var Job in FJobs do begin Inc(FAmount[0]); Inc(FAmount[QueueKind(Job.State)]); end
  else
  begin
    var Counted := FRows;
    if Empty then Counted := FSuggest;
    if Empty then FFilter := 0;
    var Marks := TStringList.Create;
    try
      Marks.Sorted := True;
      Marks.Duplicates := dupIgnore;
      if FTongue<>'' then Marks.Add(FTongue);
      for var Row in FRows do if TitleTongue(Row.Title)<>'' then Marks.Add(TitleTongue(Row.Title));
      FTongues := Marks.ToStringArray;
    finally Marks.Free; end;
    for var Row in Counted do if Empty or Fits(Row) then begin Inc(FAmount[0]); Inc(FAmount[KindOfEntry(Row)]); end;
  end;
  if FAmount[FFilter]=0 then FFilter := 0;
  if Empty then Titles(FSuggest,True)
  else if not IsQueue then Titles(FRows,False)
  else
    for var I := 0 to High(FJobs) do
    begin
      if (FFilter>0) and (QueueKind(FJobs[I].State)<>FFilter) then Continue;
      var Entry := Default(TLibraryEntry);
      if not FKnown.TryGetValue(FJobs[I].ID,Entry) and not FLoaded then Continue;
      if (FSearch<>'') and not ContainsText(Entry.Title,FSearch) then Continue;
      Add(Entry,I,'');
      FItems[High(FItems)].Moment := I;
      FItems[High(FItems)].Bytes := Max(FJobs[I].TotalBytes,FJobs[I].BytesDone);
    end;
  if not Empty and ((FSort>0) or IsQueue) then
  begin
    var Order := FSort;
    var Watched := Mode=lmHistory;
    var Queue := IsQueue;
    TArray.Sort<TItem>(FItems,TComparer<TItem>.Construct(
      function(const A, B: TItem): Integer
      begin
        Result := 0;
        if Order=2 then Result := CompareText(A.Name,B.Name)
        else if Order=1 then
          if Queue then Result := CompareValue(B.Bytes,A.Bytes)
          else if Watched then Result := CompareValue(A.Moment,B.Moment)
          else Result := CompareValue(B.Entry.Rating,A.Entry.Rating);
        if Result=0 then Result := CompareValue(B.Moment,A.Moment);
        if Result=0 then Result := CompareText(A.Entry.ItemKey,B.Entry.ItemKey);
      end));
  end;
  // The numbers of the page.
  if not Empty and FLoaded and (FSearch='') then
    if IsQueue then
    begin
      var Bytes: Int64 := 0;
      for var Job in FJobs do if Job.State=oqComplete then Inc(Bytes,Job.BytesDone);
      Fact(ugDownload,Translate('In progress'),FAmount[1]);
      Fact(ugDone,Translate('Complete'),FAmount[2],IntToStr(FAmount[2])+IfThen(Bytes>0,'  ·  '+SizeWords(Bytes),''));
      var Free_: Int64 := -1;
      if (Length(FJobs)>0) and (Length(FJobs[0].Directory)>2) and (FJobs[0].Directory[2]=':') then
        Free_ := DiskFree(Ord(UpCase(FJobs[0].Directory[1]))-64);
      if Free_>0 then Fact(ugDatabase,Translate('Free space'),0,SizeWords(Free_));
    end
    else
    begin
      var Now_ := DateTimeToUnix(Date,False);
      var Today := 0; var Week := 0; var Month := 0; var Half := 0; var Best := 0;
      for var Row in FRows do
      begin
        var Moment := IfThen(Mode=lmHistory,Row.LastPlayedUTC,Row.AddedUTC);
        for var Late in FHost.FHomeUnsaved do if (Mode=lmHistory) and (Late.ItemKey=Row.ItemKey) then Moment := Now_+1;
        Inc(Today,Ord(Moment>=Now_));
        Inc(Week,Ord(Moment>=Now_-6*86400));
        Inc(Month,Ord(Moment>=Now_-29*86400));
        Inc(Half,Ord((Row.PositionMS>0) and (Row.DurationMS>0) and (Row.PositionMS<Row.DurationMS*0.95)));
        Inc(Best,Ord(Row.Rating>=7));
      end;
      if Mode=lmHistory then
      begin
        Fact(ugClock,Translate('Today'),Today);
        Fact(ugCalendar,Translate('This week'),Week);
        Fact(ugPlay,Translate('To be continued'),Half);
      end
      else
      begin
        if Week>0 then Fact(ugLatest,Translate('This week'),Week);
        if Month>Week then Fact(ugCalendar,Translate('This month'),Month);
        if Best>0 then Fact(ugStar,Translate('Highly rated'),Best);
      end;
    end;
  Flow;
  for var Item in FItems do
    Stamp := Stamp+Item.Entry.ItemKey+#1+Item.Name+#1+Item.Meta+#1+Item.Head+#1+Item.Url+#1+IntToStr(Round(Item.Done*1000))+#2;
  for var Part in FFacts do Stamp := Stamp+Part.Value+#1;
  Stamp := Stamp+IntToStr(FAmount[0])+'.'+IntToStr(FFilter)+'.'+IntToStr(FSort)+'.'+IntToStr(FLeast)+FTongue+'.'+IntToStr(Length(FTongues))+BoolToStr(FLoaded)+FError;
  if Stamp=FStamp then Exit;
  FStamp := Stamp;
  Invalidate;
  FHost.ScheduleArtwork;
end;

function TLibraryPane.Posters: Boolean;
begin
  Result := (not IsQueue and (Mode=lmRecentlyAdded)) or (FPanelTop>=0);
end;

procedure TLibraryPane.Flow;
begin
  var Room := ClientWidth-S(14);
  var Gap := S(12);
  var Y := 0;
  FFactsTop := -1;
  FPanelTop := -1;
  if FLoaded and (FSearch='') and (Length(FRows)+Length(FJobs)=0) then
  begin
    FPanelTop := 0;
    Inc(Y,S(112)+S(18));
  end
  else if (Length(FFacts)>0) and (ClientWidth>=S(480)) then
  begin
    FFactsTop := 0;
    Inc(Y,S(72)+S(18));
  end;
  var Cols := Max(1,(Room+Gap) div (S(290)+Gap));
  if Posters then Cols := Max(2,(Room+Gap) div (S(142)+Gap));
  var W := (Room-(Cols-1)*Gap) div Cols;
  var H := S(100);
  if Posters then H := (W-S(10))*3 div 2+S(5+52);
  var Col := 0;
  var Head := '';
  FColumns := Cols;
  FHeads := nil;
  for var I := 0 to High(FItems) do
  begin
    if (FItems[I].Head<>'') and (FItems[I].Head<>Head) then
    begin
      if Col>0 then begin Inc(Y,H+Gap); Col := 0; end;
      if Head<>'' then Inc(Y,S(8));
      Head := FItems[I].Head;
      var Mark: THead;
      Mark.Words := Head;
      Mark.Top := Y;
      FHeads := FHeads+[Mark];
      Inc(Y,S(32));
    end;
    FItems[I].Space := FSurface.Side(Rect(0,0,ClientWidth,0),Col*(W+Gap),Y,W,H);
    Inc(Col);
    if Col=Cols then begin Col := 0; Inc(Y,H+Gap); end;
  end;
  if Col>0 then Inc(Y,H+Gap);
  FContent := Max(0,Y-Gap);
  ScrollTo(FGoal,False);
end;

procedure TLibraryPane.Resize;
begin
  inherited;
  if FBuffer=nil then Exit;
  Flow;
  Invalidate;
end;

procedure TLibraryPane.ScrollTo(Value: Integer; Soft: Boolean);
begin
  FGoal := EnsureRange(Value,0,Max(0,FContent-View.Height));
  if Soft then
  begin
    FGlide.MoveTo(FGoal,GetTickCount64,180);
    FClock.Enabled := True;
  end
  else FGlide.Reset(FGoal);
  if (FGoal>FContent-2*View.Height) and (Length(FRows)>0) and ((FGoal>0) or (FTaken<600)) then ReadMore;
  Invalidate;
end;

procedure TLibraryPane.Glide(Sender: TObject);
begin
  var Turning := False;
  for var I := 0 to High(FDropArrow) do
  begin
    FDropArrow[I].Advance(GetTickCount64);
    Turning := Turning or FDropArrow[I].Active;
  end;
  var Moved := FGlide.Active;
  FGlide.Advance(GetTickCount64);
  if not FGlide.Active then
  begin
    if not Turning then FClock.Enabled := False;
    if Moved then FHost.ScheduleArtwork;
  end;
  Invalidate;
end;

function TLibraryPane.CardOf(Index: Integer): TRect;
begin
  Result := FItems[Index].Space;
  Result.Offset(0,View.Top-Round(FGlide.Value));
end;

function TLibraryPane.DotsOf(const Card: TRect): TRect;
begin
  Result := FSurface.Side(Card,Card.Width-S(38),S(8),S(30),S(30));
end;

function TLibraryPane.FilterRect(Kind: Integer): TRect;
begin
  Result := TRect.Empty;
  if (FAmount[Kind]=0) or (FPanelTop>=0) then Exit; // suggestions are not counted
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.PixelsPerInch := CurrentPPI;
  Canvas.Font.Size := 9;
  Canvas.Font.Style := [];
  var Near := 0;
  for var I := 0 to Kind do
  begin
    if FAmount[I]=0 then Continue;
    var W := Canvas.TextWidth(FilterName(I)+'  '+IntToStr(FAmount[I]))+S(28);
    Result := FSurface.Side(ClientRect,Near,S(54),W,S(34));
    Inc(Near,W+S(6));
  end;
  if (Near>ClientWidth-DropRect(0).Width) and not DropRect(0).IsEmpty then Result := TRect.Empty;
end;

function TLibraryPane.FilterName(Kind: Integer): string;
begin
  if IsQueue and (Length(FJobs)>0) then
    case Kind of
      1: Exit(Translate('In progress'));
      2: Exit(Translate('Complete'));
      3: Exit(Translate('Stopped'));
    end;
  case Kind of
    1: Result := Translate('Live TV');
    2: Result := Translate('Movies');
    3: Result := Translate('Series');
  else Result := Translate('All');
  end;
end;

function TLibraryPane.SortName(Index: Integer): string;
begin
  case Index of
    0: Result := Translate('Newest first');
    1:
      if IsQueue then Result := Translate('Size')
      else if Mode=lmHistory then Result := Translate('Oldest first')
      else Result := Translate('Rating');
  else Result := Translate('Name');
  end;
end;

function TLibraryPane.DropName(Index: Integer): string;
begin
  case Index of
    1: Result := Translate('Rating');
    2: Result := Translate('Language');
  else Result := Translate('Sort');
  end;
end;

function TLibraryPane.DropValue(Index: Integer): string;
begin
  case Index of
    1: if FLeast=0 then Result := Translate('All') else Result := IntToStr(FLeast)+'+';
    2: if FTongue='' then Result := Translate('All') else Result := FTongue;
  else Result := SortName(FSort);
  end;
end;

// From the far edge inwards: order, rating, language. What finds no room
// beside the kinds is left out.
function TLibraryPane.DropRect(Index: Integer): TRect;
begin
  Result := TRect.Empty;
  if (FPanelTop>=0) or not FLoaded then Exit;
  if (Index=1) and (IsQueue or (Mode<>lmRecentlyAdded)) then Exit;
  if (Index=2) and (IsQueue or (Length(FTongues)<2)) then Exit;
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.PixelsPerInch := CurrentPPI;
  Canvas.Font.Size := 9;
  Canvas.Font.Style := [];
  var Taken := 0;
  if Index>0 then
  begin
    for var I := 0 to 3 do
      if FAmount[I]>0 then Inc(Taken,Canvas.TextWidth(FilterName(I)+'  '+IntToStr(FAmount[I]))+S(34));
    for var I := 0 to Index-1 do Inc(Taken,DropRect(I).Width+S(6));
  end;
  var Far := 0;
  for var I := 0 to Index-1 do if not DropRect(I).IsEmpty then Inc(Far,DropRect(I).Width+S(6));
  var W := Canvas.TextWidth(DropName(Index))+Canvas.TextWidth(DropValue(Index))+S(56);
  if (Index>0) and (Taken+W>ClientWidth) then Exit;
  Result := FSurface.Side(ClientRect,ClientWidth-Far-W,S(54),W,S(34));
end;

procedure TLibraryPane.OpenDrop(Index: Integer);

  procedure Add(const Words: string; Code: Integer; Chosen: Boolean);
  begin
    var Line := TMenuItem.Create(FDropMenu[Index]);
    Line.Caption := StringReplace(Words,'&','&&',[rfReplaceAll]);
    Line.Tag := Index*1000+Code;
    Line.RadioItem := True;
    Line.Checked := Chosen;
    Line.OnClick := DropPicked;
    FDropMenu[Index].Add(Line);
  end;

begin
  if PlayerMenuShows(FDropMenu[Index]) then begin ClosePlayerMenus; Exit; end;
  ClosePlayerMenus;
  FDropMenu[Index].Clear;
  FDropMenu[Index].Tag := NativeInt(Handle);
  case Index of
    0: for var I := 0 to 2 do Add(SortName(I),I,I=FSort);
    1:
      begin
        Add(Translate('All'),0,FLeast=0);
        for var I := 8 downto 5 do Add(IntToStr(I)+'+',I,FLeast=I);
      end;
  else
    Add(Translate('All'),0,FTongue='');
    for var I := 0 to High(FTongues) do Add(TongueName(FTongues[I]),I+1,FTongues[I]=FTongue);
  end;
  var Field := DropRect(Index);
  var OnScreen := TRect.Create(ClientToScreen(Field.TopLeft),ClientToScreen(Field.BottomRight));
  ShowPlayerMenu(FHost,FDropMenu[Index],ClientToScreen(Point(IfThen(PlayerIsArabic,Field.Left,Field.Right),Field.Bottom+S(4))),
    Max(Field.Width,S(150)),DropClosed,not PlayerIsArabic,@OnScreen);
  if not PlayerMenuShows(FDropMenu[Index]) then Exit;
  FDropArrow[Index].MoveTo(180,GetTickCount64,160);
  FClock.Enabled := True;
end;

procedure TLibraryPane.DropClosed(Sender: TObject);
begin
  if csDestroying in ComponentState then Exit;
  for var I := 0 to High(FDropArrow) do FDropArrow[I].MoveTo(0,GetTickCount64,160);
  FClock.Enabled := True;
end;

function TLibraryPane.FindRect: TRect;
begin
  if (FPanelTop>=0) or not FLoaded or (ClientWidth<S(420)) then Exit(TRect.Empty);
  var W := EnsureRange(ClientWidth div 3,S(180),S(280));
  Result := FSurface.Side(ClientRect,ClientWidth-W,S(8),W,S(36));
end;

function TLibraryPane.FactRect(Index: Integer): TRect;
begin
  if FFactsTop<0 then Exit(TRect.Empty);
  var Gap := S(12);
  var Count := Max(1,Length(FFacts));
  var W := (ClientWidth-S(14)-(Count-1)*Gap) div Count;
  Result := FSurface.Side(ClientRect,Index*(W+Gap),View.Top+FFactsTop-Round(FGlide.Value),W,S(72));
end;

function TLibraryPane.PanelRect: TRect;
begin
  if FPanelTop<0 then Exit(TRect.Empty);
  Result := FSurface.Side(ClientRect,0,View.Top+FPanelTop-Round(FGlide.Value),ClientWidth-S(14),S(112));
end;

function TLibraryPane.GoRect: TRect;
begin
  if (FPanelTop<0) or (ClientWidth<S(560)) then Exit(TRect.Empty);
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.PixelsPerInch := CurrentPPI;
  Canvas.Font.Size := 10;
  Canvas.Font.Style := [fsBold];
  var W := Canvas.TextWidth(Translate('Movies'))+S(62);
  var Host := PanelRect;
  Result := FSurface.Side(Host,Host.Width-W-S(20),(Host.Height-S(38)) div 2,W,S(38));
end;

procedure TLibraryPane.Typed(Sender: TObject);
begin
  FTyping.Enabled := False;
  FTyping.Enabled := True;
end;

procedure TLibraryPane.Search(Sender: TObject);
begin
  FTyping.Enabled := False;
  var Words := Copy(Trim(FFind.Text),1,256);
  if Words=FSearch then Exit;
  FSearch := Words;
  FTaken := 0;
  FReading := False;
  FHot := -1;
  ScrollTo(0,False);
  if IsQueue then Arrange;
  Reload;
end;

procedure TLibraryPane.DropPicked(Sender: TObject);
begin
  var Code := TMenuItem(Sender).Tag mod 1000;
  case TMenuItem(Sender).Tag div 1000 of
    1: FLeast := Code;
    2: if (Code>0) and (Code<=Length(FTongues)) then FTongue := FTongues[Code-1] else FTongue := '';
  else FSort := Code;
  end;
  FHot := -1;
  FMoreTries := 0;
  Arrange;
  ScrollTo(0,False);
  FillUp;
end;

procedure TLibraryPane.VisibleArt(Wanted: TList<string>);
begin
  for var I := 0 to High(FItems) do
  begin
    var Card := CardOf(I);
    if (FItems[I].Url<>'') and (Card.Bottom>View.Top-S(110)) and (Card.Top<View.Bottom+S(110)) and
       not Wanted.Contains(FItems[I].Url) then Wanted.Add(FItems[I].Url);
  end;
end;

procedure TLibraryPane.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TLibraryPane.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin
  Msg.Result := DLGC_WANTARROWS;
end;

procedure TLibraryPane.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FHot := -1;
  FHotDots := False;
  FHotFilter := -1;
  FHotDrop := -1;
  FHotGo := False;
  Invalidate;
end;

procedure TLibraryPane.Paint;
var
  Edge: Cardinal;
  C: TCanvas;

  procedure DrawPoster(G: TGPGraphics; Index: Integer);
  begin
    var Card := CardOf(Index);
    var Hot := Index=FHot;
    FSurface.RoundRect(G,Card,S(12),IfThen(Hot,MixColor(DP_COLOR_ELEVATED,DP_COLOR_TEXT,0.08),DP_COLOR_ELEVATED));
    var Art := Rect(Card.Left+S(5),Card.Top+S(5),Card.Right-S(5),Card.Bottom-S(52));
    var Logo: TGPImage := nil;
    var Url := FItems[Index].Url;
    if (FHost.FLogoCache<>nil) and (Url<>'') then FHost.FLogoCache.TryGetValue(Url,Logo);
    if (Logo=nil) or (Logo.GetWidth=0) then
    begin
      if (Url='') and (FItems[Index].Job<0) then
      begin
        var Year: string;
        FSurface.DrawNameArt(G,C,PlainTitle(FItems[Index].Name,Year),Art,S(9));
      end
      else
      begin
        FSurface.RoundRect(G,Art,S(9),MixColor(DP_COLOR_ELEVATED,DP_COLOR_TEXT,0.07));
        DrawUiGlyph(G,FItems[Index].Glyph,Art.CenterPoint.X,Art.CenterPoint.Y,S(30),MakeGDIColor(DP_COLOR_MUTED));
      end;
    end
    else FSurface.DrawPicture(G,Url,Logo,Art,S(9),FItems[Index].Kind>1);
    FSurface.TextAtCanvas(C,FItems[Index].Name,Rect(Card.Left+S(10),Card.Bottom-S(47),Card.Right-S(10),Card.Bottom-S(26)),9,DP_COLOR_TEXT,True,False);
    FSurface.TextAtCanvas(C,FItems[Index].Meta,Rect(Card.Left+S(10),Card.Bottom-S(27),Card.Right-S(10),Card.Bottom-S(8)),8,DP_COLOR_MUTED,False,False);
    if not Hot then Exit;
    var Dots := DotsOf(Card);
    FSurface.RoundRect(G,Dots,S(9),RGB(20,20,22),clNone,IfThen(FHotDots,235,185));
    DrawUiGlyph(G,ugMore,Dots.CenterPoint.X,Dots.CenterPoint.Y,S(17),MakeGDIColor(clWhite));
  end;

  procedure DrawFacts(G: TGPGraphics);
  begin
    for var I := 0 to High(FFacts) do
    begin
      var R := FactRect(I);
      if R.IsEmpty or (R.Bottom<View.Top) then Exit;
      FSurface.DrawGlass(G,R,S(14),False);
      var Badge := FSurface.Side(R,S(14),(R.Height-S(42)) div 2,S(42),S(42));
      FSurface.RoundRect(G,Badge,S(12),DP_COLOR_ACCENT,clNone,28);
      DrawUiGlyph(G,FFacts[I].Glyph,Badge.CenterPoint.X,Badge.CenterPoint.Y,S(21),MakeGDIColor(DP_COLOR_ACCENT));
      var Words := FSurface.Side(R,S(68),0,R.Width-S(76),R.Height);
      var Middle := R.CenterPoint.Y;
      FSurface.TextAtCanvas(C,FFacts[I].Value,Rect(Words.Left,Middle-S(24),Words.Right,Middle+S(3)),13,DP_COLOR_TEXT,True,False);
      FSurface.TextAtCanvas(C,FFacts[I].Words,Rect(Words.Left,Middle+S(2),Words.Right,Middle+S(22)),9,DP_COLOR_MUTED,False,False);
    end;
  end;

  // An empty page says what it is for and where to begin.
  procedure DrawPanel(G: TGPGraphics);
  begin
    var R := PanelRect;
    if R.IsEmpty or (R.Bottom<View.Top) then Exit;
    FSurface.DrawGlass(G,R,S(16),False);
    var Badge := FSurface.Side(R,S(20),(R.Height-S(64)) div 2,S(64),S(64));
    FSurface.RoundRect(G,Badge,S(18),DP_COLOR_ACCENT,clNone,28);
    DrawUiGlyph(G,RailTools[FTool].Glyph,Badge.CenterPoint.X,Badge.CenterPoint.Y,S(31),MakeGDIColor(DP_COLOR_ACCENT));
    var Go := GoRect;
    var Words := FSurface.Side(R,S(104),0,R.Width-S(120)-IfThen(Go.IsEmpty,0,Go.Width+S(20)),R.Height);
    var Middle := R.CenterPoint.Y;
    var Note := Translate('What you open from this source appears here.');
    if IsQueue then Note := Translate('You have not downloaded anything. What you download from the menu of a title appears here.')
    else if Mode=lmRecentlyAdded then Note := Translate('Titles your source adds appear here.');
    FSurface.TextAtCanvas(C,Translate(IfThen(IsQueue,'No downloads yet','Nothing here yet')),Rect(Words.Left,Middle-S(27),Words.Right,Middle+S(1)),13,DP_COLOR_TEXT,True,False);
    FSurface.TextAtCanvas(C,Note,Rect(Words.Left,Middle+S(3),Words.Right,Middle+S(25)),10,DP_COLOR_MUTED,False,False);
    if Go.IsEmpty then Exit;
    FSurface.RoundRect(G,Go,S(11),ButtonFill(True,Ord(FHotGo),0));
    var Sign := FSurface.Side(Go,S(14),0,S(20),Go.Height);
    DrawUiGlyph(G,ugFilm,Sign.CenterPoint.X,Sign.CenterPoint.Y,S(18),MakeGDIColor(DP_COLOR_BG));
    FSurface.TextAtCanvas(C,Translate('Movies'),FSurface.Side(Go,S(42),0,Go.Width-S(48),Go.Height),10,DP_COLOR_BG,True,False);
  end;

  procedure DrawItem(G: TGPGraphics; Index: Integer);
  begin
    if Posters then begin DrawPoster(G,Index); Exit; end;
    var Card := CardOf(Index);
    var Hot := Index=FHot;
    FSurface.RoundRect(G,Card,S(12),IfThen(Hot,MixColor(DP_COLOR_ELEVATED,DP_COLOR_TEXT,0.06),DP_COLOR_ELEVATED));
    var Poster := FItems[Index].Kind>1;
    var Art := FSurface.TilePicture(Card,Poster);
    var Logo: TGPImage := nil;
    var Url := FItems[Index].Url;
    if (FHost.FLogoCache<>nil) and (Url<>'') then FHost.FLogoCache.TryGetValue(Url,Logo);
    if (Logo=nil) or (Logo.GetWidth=0) then
    begin
      FSurface.RoundRect(G,Art,S(9),MixColor(DP_COLOR_ELEVATED,DP_COLOR_TEXT,0.07));
      DrawUiGlyph(G,FItems[Index].Glyph,Art.CenterPoint.X,Art.CenterPoint.Y,S(24),MakeGDIColor(DP_COLOR_MUTED));
    end
    else FSurface.DrawPicture(G,Url,Logo,Art,S(9),Poster);
    var From := Art.Width+S(8+13);
    var Wide := Card.Width-From-S(44);
    C.Font.Name := PlayerUIFont;
    C.Font.Size := 10;
    C.Font.Style := [fsBold];
    C.Font.Color := DP_COLOR_TEXT;
    SetBkMode(C.Handle,TRANSPARENT);
    var Flags: Cardinal := DT_WORDBREAK or DT_NOPREFIX or DT_END_ELLIPSIS or DT_EDITCONTROL;
    if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
    var Line := C.TextHeight('Ag');
    var Box := Rect(0,0,Wide,Line*2);
    var Name := FItems[Index].Name;
    DrawTextW(C.Handle,PWideChar(Name),Length(Name),Box,Flags or DT_CALCRECT);
    var Tall := EnsureRange(Box.Height,Line,Line*2);
    var Bar := FItems[Index].Done>=0;
    var Total := Tall+S(3)+S(18)+IfThen(Bar,S(11),0);
    var Top := (Card.Height-Total) div 2;
    Box := FSurface.Side(Card,From,Top,Wide,Tall);
    DrawTextW(C.Handle,PWideChar(Name),Length(Name),Box,Flags);
    FSurface.TextAtCanvas(C,FItems[Index].Meta,FSurface.Side(Card,From,Top+Tall+S(3),Card.Width-From-S(12),S(18)),9,DP_COLOR_MUTED,False,False);
    if Bar then
    begin
      Wide := Card.Width-From-S(16);
      FSurface.RoundRect(G,FSurface.Side(Card,From,Top+Total-S(4),Wide,S(4)),S(2),DP_COLOR_TEXT,clNone,40);
      if FItems[Index].Done>0 then
        FSurface.RoundRect(G,FSurface.Side(Card,From,Top+Total-S(4),Max(S(4),Round(Wide*FItems[Index].Done)),S(4)),S(2),DP_COLOR_ACCENT);
    end;
    var Dots := DotsOf(Card);
    if Hot and FHotDots then FSurface.RoundRect(G,Dots,S(9),DP_COLOR_TEXT,clNone,26);
    DrawUiGlyph(G,ugMore,Dots.CenterPoint.X,Dots.CenterPoint.Y,S(17),
      MakeGDIColor(IfThen(Hot and FHotDots,DP_COLOR_TEXT,DP_COLOR_MUTED)));
  end;

begin
  var Seen := TList<string>.Create;
  try
    VisibleArt(Seen);
    FHost.PrimeArtwork(Seen.ToArray);
  finally Seen.Free; end;
  FBuffer.SetSize(Max(1,ClientWidth),Max(1,ClientHeight));
  C := FBuffer.Canvas;
  C.Font.PixelsPerInch := CurrentPPI;
  C.Font.Quality := fqClearType;
  C.Brush.Style := bsSolid;
  C.Brush.Color := DP_COLOR_SURFACE;
  C.FillRect(ClientRect);
  Edge := DT_LEFT;
  if PlayerIsArabic then Edge := DT_RIGHT;
  var Title := Translate(RailTools[FTool].Name);
  C.Font.Name := PlayerUIFont;
  C.Font.Size := 16;
  C.Font.Style := [fsBold];
  var Wide := C.TextWidth(Title)+S(6);
  FSurface.TextAtCanvas(C,Title,FSurface.Side(ClientRect,0,S(4),Wide,S(44)),16,DP_COLOR_TEXT,True,False);
  if (Length(FItems)>0) and (FPanelTop<0) then
  begin
    var Amount := FormatFloat('#,##0',Length(FItems),TFormatSettings.Invariant);
    if (FNext>=0) and not IsQueue then Amount := Amount+'+';
    FSurface.TextAtCanvas(C,Amount,FSurface.Side(ClientRect,Wide+S(8),S(8),S(80),S(40)),9,DP_COLOR_MUTED,False,False);
  end;
  var G := SmoothGraphics(C.Handle);
  try
    for var I := 0 to 3 do
    begin
      var R := FilterRect(I);
      if R.IsEmpty then Continue;
      var Fill := ButtonFill(False,Ord(I=FHotFilter),0);
      if I=FFilter then Fill := SelectedFill(Ord(I=FHotFilter));
      FSurface.RoundRect(G,R,S(10),Fill);
      C.Font.Size := 9;
      C.Font.Style := [];
      var NameWide := C.TextWidth(FilterName(I)+' ');
      FSurface.TextAtCanvas(C,FilterName(I),FSurface.Side(R,S(14),0,NameWide+S(4),R.Height),9,
        IfThen(I=FFilter,DP_COLOR_TEXT,MixColor(DP_COLOR_MUTED,DP_COLOR_TEXT,0.3)),False,False);
      FSurface.TextAtCanvas(C,IntToStr(FAmount[I]),FSurface.Side(R,S(14)+NameWide,0,R.Width-S(20)-NameWide,R.Height),9,
        IfThen(I=FFilter,DP_COLOR_ACCENT,DP_COLOR_MUTED),False,False);
    end;
    for var I := 0 to High(FDropMenu) do
    begin
      var Field := DropRect(I);
      if Field.IsEmpty then Continue;
      FSurface.RoundRect(G,Field,S(10),ButtonFill(False,Ord((FHotDrop=I) or (FDropArrow[I].Value>0)),0));
      C.Font.Size := 9;
      C.Font.Style := [];
      var NameWide := C.TextWidth(DropName(I))+S(8);
      FSurface.TextAtCanvas(C,DropName(I),FSurface.Side(Field,S(12),0,NameWide,Field.Height),9,DP_COLOR_MUTED,False,False);
      FSurface.TextAtCanvas(C,DropValue(I),FSurface.Side(Field,S(12)+NameWide,0,Field.Width-NameWide-S(36),Field.Height),9,
        IfThen((I>0) and ((I=1) and (FLeast>0) or (I=2) and (FTongue<>'')),DP_COLOR_ACCENT,DP_COLOR_TEXT),False,False);
      var Arrow := FSurface.Side(Field,Field.Width-S(24),0,S(16),Field.Height).CenterPoint;
      var Kept := G.Save;
      G.TranslateTransform(Arrow.X,Arrow.Y);
      G.RotateTransform(FDropArrow[I].Value);
      DrawPremiumGlyph(G,pgChevronDown,0,0,S(16),MakeGDIColor(DP_COLOR_MUTED));
      G.Restore(Kept);
    end;
    var Find := FindRect;
    var Again := FFind.Visible=Find.IsEmpty;
    if Again then FFind.Visible := not Find.IsEmpty;
    if not Find.IsEmpty then
    begin
      FSurface.RoundRect(G,Find,S(10),DP_COLOR_ELEVATED);
      var Sign := FSurface.Side(Find,S(10),0,S(18),Find.Height);
      DrawUiGlyph(G,ugSearch,Sign.CenterPoint.X,Sign.CenterPoint.Y,S(16),MakeGDIColor(DP_COLOR_MUTED));
      var Box := FSurface.Side(Find,S(36),(Find.Height-S(18)) div 2,Find.Width-S(46),S(18));
      if FFind.BoundsRect<>Box then begin FFind.BoundsRect := Box; Again := True; end;
    end;
    // Shown or moved in the middle of a paint: its surroundings once more.
    if Again then InvalidateRect(Handle,nil,False);
  finally G.Free; end;
  if not FLoaded and (FError='') then
  begin
    // Everything in its place while it is looked up.
    G := SmoothGraphics(C.Handle);
    try
      var Room := ClientWidth-S(14);
      var Gap := S(12);
      for var I := 0 to 2 do FSurface.Bone(G,FSurface.Side(ClientRect,I*S(96),S(54),S(88),S(34)),S(10),Self);
      var Y := View.Top;
      if ClientWidth>=S(480) then
      begin
        for var I := 0 to 3 do
        begin
          var W := (Room-3*Gap) div 4;
          var R := FSurface.Side(ClientRect,I*(W+Gap),Y,W,S(72));
          FSurface.DrawGlass(G,R,S(14),False);
          FSurface.Bone(G,FSurface.Side(R,S(14),S(15),S(42),S(42)),S(12),Self);
          FSurface.Bone(G,FSurface.Side(R,S(68),S(20),S(40),S(12)),S(6),Self);
          FSurface.Bone(G,FSurface.Side(R,S(68),S(43),Max(S(20),(W-S(80))*7 div 10),S(9)),S(4),Self);
        end;
        Inc(Y,S(90));
      end;
      if not IsQueue then
      begin
        FSurface.Bone(G,FSurface.Side(ClientRect,S(2),Y+S(7),S(110),S(11)),S(5),Self);
        Inc(Y,S(32));
      end;
      var Cols := Max(1,(Room+Gap) div (S(290)+Gap));
      if Posters then Cols := Max(2,(Room+Gap) div (S(142)+Gap));
      var W := (Room-(Cols-1)*Gap) div Cols;
      var H := S(100);
      if Posters then H := (W-S(10))*3 div 2+S(5+52);
      while Y<View.Bottom do
      begin
        for var I := 0 to Cols-1 do
        begin
          var R := FSurface.Side(ClientRect,I*(W+Gap),Y,W,H);
          if not Posters then begin FSurface.BoneCard(G,R,True,True,Self); Continue; end;
          FSurface.RoundRect(G,R,S(12),DP_COLOR_ELEVATED);
          FSurface.Bone(G,Rect(R.Left+S(5),R.Top+S(5),R.Right-S(5),R.Bottom-S(52)),S(9),Self);
          FSurface.Bone(G,FSurface.Side(R,S(10),H-S(41),(W-S(20))*8 div 10,S(10)),S(5),Self);
          FSurface.Bone(G,FSurface.Side(R,S(10),H-S(22),(W-S(20))*5 div 10,S(8)),S(4),Self);
        end;
        Inc(Y,H+Gap);
      end;
    finally G.Free; end;
  end
  else if (Length(FItems)=0) and (FPanelTop<0) then
  begin
    var Note := FError;
    if Note='' then Note := Translate('No matches');
    FSurface.TextAtCanvas(C,Note,Rect(0,View.Top+S(60),ClientWidth,View.Top+S(92)),11,DP_COLOR_MUTED,False,True);
  end
  else
  begin
    var State := SaveDC(C.Handle);
    try
      IntersectClipRect(C.Handle,0,View.Top,ClientWidth,View.Bottom);
      G := SmoothGraphics(C.Handle);
      try
        DrawFacts(G);
        DrawPanel(G);
        for var Mark in FHeads do
        begin
          var Y := View.Top+Mark.Top-Round(FGlide.Value);
          if (Y>View.Bottom) or (Y+S(32)<View.Top) then Continue;
          FSurface.TextAtCanvas(C,Mark.Words,FSurface.Side(ClientRect,S(2),Y,ClientWidth-S(20),S(24)),10,
            MixColor(DP_COLOR_MUTED,DP_COLOR_TEXT,0.35),True,False);
        end;
        for var I := 0 to High(FItems) do
        begin
          var Card := CardOf(I);
          if (Card.Bottom>View.Top) and (Card.Top<View.Bottom) then DrawItem(G,I);
        end;
        var Thumb := ThumbRect;
        if not Thumb.IsEmpty then FSurface.RoundRect(G,Thumb,Thumb.Width div 2,DP_COLOR_TEXT,clNone,IfThen(FDragging,110,70));
      finally G.Free; end;
    finally RestoreDC(C.Handle,State); end;
  end;
  Canvas.Draw(0,0,FBuffer);
end;

function TLibraryPane.ThumbRect: TRect;
begin
  var Room := View.Height;
  if FContent<=Room then Exit(TRect.Empty);
  var H := Max(S(32),MulDiv(Room,Room,FContent));
  Result := FSurface.Side(ClientRect,ClientWidth-S(6),
    View.Top+Round((Room-H)*EnsureRange(FGlide.Value/(FContent-Room),0.0,1.0)),S(5),H);
end;

procedure TLibraryPane.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FDragging then
  begin
    var Thumb := ThumbRect;
    ScrollTo(Round((Y-FGrab-View.Top)*(FContent-View.Height)/Max(1,View.Height-Thumb.Height)),False);
    Exit;
  end;
  var Spot := Point(X,Y);
  var Hot := ItemAt(Spot);
  var Dots := (Hot>=0) and PtInRect(DotsOf(CardOf(Hot)),Spot);
  var Chip := -1;
  for var I := 0 to 3 do if PtInRect(FilterRect(I),Spot) then Chip := I;
  var Order := -1;
  for var I := 0 to High(FDropMenu) do if PtInRect(DropRect(I),Spot) then Order := I;
  var Go := PtInRect(GoRect,Spot);
  if (Hot<>FHot) or (Dots<>FHotDots) or (Chip<>FHotFilter) or (Order<>FHotDrop) or (Go<>FHotGo) then
  begin
    FHotDrop := Order;
    FHotGo := Go;
    FHot := Hot;
    FHotDots := Dots;
    FHotFilter := Chip;
    Invalidate;
  end;
  Cursor := IfThen((Hot>=0) or (Chip>=0) or (Order>=0) or Go,crHandPoint,crDefault);
end;

function TLibraryPane.ItemAt(const Spot: TPoint): Integer;
begin
  if PtInRect(View,Spot) then
    for Result := 0 to High(FItems) do if PtInRect(CardOf(Result),Spot) then Exit;
  Result := -1;
end;

procedure TLibraryPane.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if CanFocus then SetFocus;
  var Spot := Point(X,Y);
  var Thumb := ThumbRect;
  if not Thumb.IsEmpty and (Button=mbLeft) then
  begin
    var Grip := Thumb;
    InflateRect(Grip,S(4),0);
    if PtInRect(Grip,Spot) then begin FDragging := True; FGrab := Y-Thumb.Top; Exit; end;
  end;
  for var I := 0 to 3 do
    if (Button=mbLeft) and PtInRect(FilterRect(I),Spot) then
    begin
      if I<>FFilter then begin FFilter := I; FHot := -1; Arrange; ScrollTo(0,False); end;
      Exit;
    end;
  if (Button=mbLeft) and PtInRect(GoRect,Spot) then
  begin
    FHost.ChangeLibrarySection(FHost.FLibrarySections[2]);
    Exit;
  end;
  if Button=mbLeft then
    for var I := 0 to High(FDropMenu) do
      if PtInRect(DropRect(I),Spot) then begin OpenDrop(I); Exit; end;
  var Item := ItemAt(Spot);
  if Item<0 then Exit;
  if (Button=mbRight) or PtInRect(DotsOf(CardOf(Item)),Spot) then ShowMenu(Item)
  else if Button=mbLeft then Open(Item);
end;

procedure TLibraryPane.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FDragging then
  begin
    FDragging := False;
    FHost.ScheduleArtwork;
    Invalidate;
  end;
end;

function TLibraryPane.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  ScrollTo(FGoal-MulDiv(WheelDelta,S(112),120),True);
  Result := True;
end;

procedure TLibraryPane.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if Length(FItems)=0 then Exit;
  var Next := FHot;
  var Step := 0;
  case Key of
    VK_RIGHT: Step := IfThen(PlayerIsArabic,-1,1);
    VK_LEFT: Step := IfThen(PlayerIsArabic,1,-1);
    VK_DOWN: Step := FColumns;
    VK_UP: Step := -FColumns;
    VK_NEXT: Step := 4*FColumns;
    VK_PRIOR: Step := -4*FColumns;
    VK_HOME: Step := -Length(FItems);
    VK_END: Step := Length(FItems);
    VK_RETURN: begin Key := 0; if FHot>=0 then Open(FHot); Exit; end;
    VK_APPS: begin Key := 0; if FHot>=0 then ShowMenu(FHot); Exit; end;
  else Exit;
  end;
  Key := 0;
  if Next<0 then Next := 0 else Next := EnsureRange(Next+Step,0,High(FItems));
  FHot := Next;
  FHotDots := False;
  var R := FItems[Next].Space;
  if R.Top<FGoal then ScrollTo(IfThen(Next<FColumns,0,R.Top-S(4)),True)
  else if R.Bottom>FGoal+View.Height then ScrollTo(R.Bottom-View.Height+S(4),True);
  Invalidate;
end;

procedure TLibraryPane.Open(Index: Integer);
begin
  var Item := FItems[Index];
  if Item.Job<0 then begin FHost.OpenLibraryEntry(Item.Entry); Exit; end;
  var Action := 1;
  case FJobs[Item.Job].State of
    oqComplete: Action := 3;
    oqQueued,oqRunning: Action := 0;
  end;
  FHost.OfflineAction(FJobs[Item.Job],Item.Entry,Action);
  Reload;
end;

procedure TLibraryPane.ShowMenu(Index: Integer);

  procedure Add(const Words: string; Code: Integer);
  begin
    var Line := TMenuItem.Create(FMenu);
    Line.Caption := Words;
    Line.Tag := Code;
    Line.OnClick := MenuPicked;
    FMenu.Items.Add(Line);
  end;

begin
  if PlayerMenuJustClosed(FMenu.Items) and (FPicked.Entry.ItemKey=FItems[Index].Entry.ItemKey) then Exit;
  ClosePlayerMenus;
  FMenu.Items.Clear;
  FHot := Index;
  FPicked := FItems[Index];
  if FPicked.Job>=0 then
  begin
    FPickedJob := FJobs[FPicked.Job];
    case FPickedJob.State of
      oqComplete: Add(IPTVText('Play completed file','تشغيل الملف المكتمل'),3);
      oqQueued,oqRunning: Add(IPTVText('Pause','إيقاف مؤقت'),0);
    else Add(IPTVText('Resume / retry','استئناف / إعادة المحاولة'),1);
    end;
    if not (FPickedJob.State in [oqComplete,oqCancelled]) then Add(IPTVText('Cancel download','إلغاء التنزيل'),2);
    Add('-',0);
    Add(IPTVText('Download details','تفاصيل التنزيل'),4);
  end
  else
  begin
    Add(IPTVText('Play / open series','تشغيل / فتح المسلسل'),0);
    if FPicked.Kind=3 then Add(IPTVText('Next unwatched episode','الحلقة التالية غير المشاهدة'),4);
    Add('-',0);
    Add(IPTVText('Toggle favorite','إضافة / إزالة من المفضلة'),1);
    if FPicked.Kind>1 then
    begin
      Add(IPTVText('Toggle watchlist','إضافة / إزالة من قائمة المشاهدة'),2);
      Add(IPTVText('Toggle watched','تبديل شاهدته / لم أشاهده'),3);
      Add('-',0);
      Add(IPTVText('Verified alternatives','بدائل موثقة الهوية'),5);
      if FPicked.Entry.Kind<>'Series' then Add(IPTVText('Download this title','تنزيل هذا العنوان'),6);
    end;
  end;
  var Dots := DotsOf(CardOf(Index));
  var Spot := Point(IfThen(PlayerIsArabic,Dots.Left,Dots.Right),Dots.Bottom+S(2));
  ShowPlayerMenu(FHost,FMenu.Items,ClientToScreen(Spot),0,nil,not PlayerIsArabic);
  Invalidate;
end;

procedure TLibraryPane.MenuPicked(Sender: TObject);
begin
  var Code := TMenuItem(Sender).Tag;
  if FPicked.Job>=0 then FHost.OfflineAction(FPickedJob,FPicked.Entry,Code)
  else FHost.LibraryEntryAction(FPicked.Entry,Code);
  Reload;
end;

{ Of the library window }

// Looks up the titles behind saved downloads; one that may not be shown stays empty.
procedure TFrmIPTV.FindQueued(const Rows: TArray<TQueueStatus>; const Done: TProc<TArray<TLibraryEntry>>);
begin
  var Jobs := Copy(Rows);
  var Profile := FCoreProfile;
  if Profile='' then Profile := 'default';
  var Work := ScheduleIPTVTask('offline-manager:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel: IIPTVCancelToken)
    begin
      var Entries: TArray<TLibraryEntry>;
      SetLength(Entries,Length(Jobs));
      try
        var DB := TLibraryDatabase.Create(function: Boolean begin Result := Cancel.Cancelled; end);
        try
          for var I := 0 to High(Jobs) do
          begin
            var Entry: TLibraryEntry;
            if not DB.FindItem(Jobs[I].SourceKey,Jobs[I].ItemKey,Profile,Entry) or
              not SameText(Trim(Jobs[I].Title),Trim(Copy(Entry.Title,1,512))) or
              ((Jobs[I].ContentIdentity<>'') and (Jobs[I].ContentIdentity<>Entry.CanonicalKey)) then Continue;
            var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Entry.SourceKey);
            try if Policy.MayAccess(Entry.CategoryKey) then Entries[I] := Entry; finally Policy.Free; end;
          end;
        finally DB.Free; end;
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure begin if not Cancel.Cancelled then Done(Entries); end));
    end);
  if Work=nil then
  begin
    var None: TArray<TLibraryEntry>;
    SetLength(None,Length(Jobs));
    Done(None);
  end;
end;

function TFrmIPTV.OpenPage(Tool: Integer): Boolean;
begin
  Result := False;
  if FClosingForm or not Showing or not Assigned(FStudioSurface) or not FStudioSurface.Visible or
     pnlWelcomeHub.Visible then Exit;
  Result := True;
  if FStudioSurface.FPageTool=Tool then Exit;
  FStudioSurface.CloseSeriesPane;
  FStudioSurface.FPageTool := Tool;
  FStudioSurface.SettleNav;
  if Tool=AccountPage then FStudioSurface.FSeriesPane := TAccountPane.CreatePage(FStudioSurface)
  else FStudioSurface.FSeriesPane := TLibraryPane.CreatePage(FStudioSurface,Tool);
  FStudioSurface.FSeriesPane.BringToFront;
  FStudioSurface.PositionInputs;
  FStudioSurface.Invalidate;
  if FStudioSurface.FSeriesPane.CanFocus then FStudioSurface.FSeriesPane.SetFocus;
end;

// Something was played, fetched or changed: an open page shows it now.
procedure TFrmIPTV.RefreshPage;
begin
  if Assigned(FStudioSurface) and (FStudioSurface.FPageTool>=0) and
     (FStudioSurface.FSeriesPane is TLibraryPane) then TLibraryPane(FStudioSurface.FSeriesPane).Reload;
end;

// The newest films and series of a portal: two pages of each, at most every ten minutes.
procedure TFrmIPTV.AskLatest;
begin
  if (FStalkerPortal='') or (FStalkerMAC='') then Exit;
  var Scope := CurrentSourceKey;
  if (FLatestScope=Scope) and (GetTickCount64<FLatestAt+600000) then Exit;
  if FLatestScope<>Scope then FLatestPage := 0;
  FLatestScope := Scope;
  FLatestAt := GetTickCount64;
  AskLatestPages(1,2);
end;

// One page after the other: a portal does not take many questions at once.
procedure TFrmIPTV.AskLatestPages(First, Last: Integer);
begin
  if (FStalkerPortal='') or (FStalkerMAC='') or (First>Last) or (First>40) then Exit;
  FLatestPage := Max(FLatestPage,First);
  var Scope := CurrentSourceKey;
  var Portal := FStalkerPortal;
  var MAC := FStalkerMAC;
  var Generation := FPreviewGeneration;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Waiting: TArray<Integer>;
  SetLength(Waiting,1);
  Waiting[0] := 2;
  for var Kind in TArray<string>.Create('vod','series') do
    LoadStalkerPage(Portal,MAC,Kind,'','',First,
      function: Boolean begin Result := Alive() and (Generation=FPreviewGeneration); end,
      procedure(Content: string; Success: Boolean; Rows, Total, RequestedPage: Integer)
      begin
        var Titles := TObjectList<TIPTVChannel>.Create(True);
        var GuideURL: string;
        try if Success then ParseCatalog(Content,Titles,GuideURL); except Success := False; end;
        TThread.Queue(nil,TThreadProcedure(procedure
        begin
          try
            if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
            if not Success then begin if First=1 then FLatestAt := 0; Exit; end;
            var Found: TArray<TLibraryEntry> := nil;
            var Items: TArray<TIPTVCatalogItem> := nil;
            for var Ch in Titles do
            begin
              var Row := EntryOfChannel(Ch);
              Row.SourceKey := Scope;
              Row.ItemKey := ScopedItemKey(Scope,Ch.MediaKind,Ch.ProviderID,Ch.StreamUrl);
              if (Row.ItemKey='') or (Trim(Row.Title)='') then Continue;
              var Item := Default(TIPTVCatalogItem);
              Item.StreamURL := Ch.StreamUrl;
              Item.PlaybackOptions := Copy(Ch.PlaybackOptions);
              Found := Found+[Row];
              Items := Items+[Item];
            end;
            KeepTitles(Scope,Portal,MAC,Found,Items);
            Dec(Waiting[0]);
            if Waiting[0]=0 then AskLatestPages(First+1,Last);
          finally Titles.Free; end;
        end));
      end);
end;

procedure TFrmIPTV.KeepTitles(const Scope, Portal, MAC: string; const Found: TArray<TLibraryEntry>; const Items: TArray<TIPTVCatalogItem>);
begin
  if Length(Found)=0 then Exit;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Where := Scope; var Server := Portal; var Device := MAC;
  var Rows := Copy(Found); var Links := Copy(Items);
  ScheduleIPTVTask('catalog-latest:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel: IIPTVCancelToken)
    begin
      for var Attempt := 1 to 20 do
      begin
        if Cancel.Cancelled then Exit;
        try
          var DB := TLibraryDatabase.Create(function: Boolean begin Result := Cancel.Cancelled; end);
          try
            DB.SaveBatch(Where,Rows);
            StoreLibraryLocators(DB,Where,Rows,Links,Server,Device);
          finally DB.Free; end;
          TThread.Queue(nil,TThreadProcedure(procedure begin if Alive() then RefreshPage; end));
          Exit;
        except end; // another writer has the library: again in a moment
        Sleep(500);
      end;
    end);
end;

// Asks the portal once more for a title that came without a picture. While it
// still has none, the picture of the same title in another language serves.
procedure TFrmIPTV.AskPicture(const Entry: TLibraryEntry);
begin
  if FPictureBusy or (GetTickCount64<FPictureNext) or (FStalkerPortal='') or (FStalkerMAC='') then Exit;
  var Year: string;
  var Plain := PlainTitle(Entry.Title,Year);
  FPictureAsked.AddOrSetValue(Entry.ItemKey,GetTickCount64);
  if Length(Plain)<2 then Exit;
  FPictureBusy := True;
  var Wanted := Entry;
  var Scope := CurrentSourceKey;
  var Portal := FStalkerPortal;
  var MAC := FStalkerMAC;
  var Generation := FPreviewGeneration;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  LoadStalkerPage(Portal,MAC,IfThen(Entry.Kind='Series','series','vod'),'','',1,
    function: Boolean begin Result := Alive(); end,
    procedure(Content: string; Success: Boolean; Rows, Total, RequestedPage: Integer)
    begin
      var Titles := TObjectList<TIPTVChannel>.Create(True);
      var GuideURL: string;
      try if Success then ParseCatalog(Content,Titles,GuideURL); except Success := False; end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        try
          if not Alive() then Exit;
          FPictureBusy := False;
          FPictureNext := GetTickCount64+1200;
          if not Success or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
          var Found: TArray<TLibraryEntry> := nil;
          var Items: TArray<TIPTVCatalogItem> := nil;
          var Own := -1;
          var Lent := '';
          for var Ch in Titles do
          begin
            var Row := EntryOfChannel(Ch);
            Row.SourceKey := Scope;
            Row.ItemKey := ScopedItemKey(Scope,Ch.MediaKind,Ch.ProviderID,Ch.StreamUrl);
            if (Row.ItemKey='') or (Trim(Row.Title)='') then Continue;
            if Row.ItemKey=Wanted.ItemKey then
            begin
              Own := Length(Found);
              var Item := Default(TIPTVCatalogItem);
              Item.StreamURL := Ch.StreamUrl;
              Item.PlaybackOptions := Copy(Ch.PlaybackOptions);
              Found := Found+[Row];
              Items := Items+[Item];
            end
            else if (Lent='') and (Row.Artwork<>'') and (Row.Kind=Wanted.Kind) then
            begin
              var Other: string;
              if SameText(NormalizeLibraryText(PlainTitle(Row.Title,Other)),NormalizeLibraryText(Plain)) and
                 ((Year='') or (Other='') or (Year=Other)) then Lent := Row.Artwork;
            end;
          end;
          if Own<0 then Exit;
          if Found[Own].Artwork='' then Found[Own].Artwork := Lent;
          Found[Own].AddedUTC := Wanted.AddedUTC; // the page stays in its order
          if Found[Own].Artwork<>'' then KeepTitles(Scope,Portal,MAC,Found,Items);
        finally Titles.Free; end;
      end));
    end,nil,'',nil,'',Plain);
end;
