procedure TFrmIPTV.LoadGuideAsync(const DataOrPath:string;FromFile:Boolean);
begin
  Inc(FGuideParseSerial);
  var Serial:=FGuideParseSerial; var Generation:=FPreviewGeneration; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Scope:=CurrentSourceKey;
  // The primary feed is a stable slot. A changed XML body is a new generation,
  // not an additional feed that can keep stale programme descriptions alive.
  var GuideID:=THashSHA2.GetHashString(Scope+#0+'primary-guide');
  var Channel:=SelectedChannel; var ChannelID:=''; var Key:='';
  if Channel<>nil then begin ChannelID:=Channel.TvgId; if ChannelID='' then ChannelID:=Channel.ProviderID; Key:=Channel.FavoriteKey; end;
  CancelIPTVTasks('guide-import:'+Scope+':');
  var Task:=ScheduleIPTVTask('guide-import:'+Scope+':'+UIntToStr(Serial),tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Success:=False; var Items:TArray<TProgramme>:=nil; var Temp:=''; var Count:=0;
      var IsCancelled:TFunc<Boolean>:=function:Boolean begin Result:=Cancel.Cancelled or not Alive(); end;
      try
        var Store:=TEPGStore.Create(IsCancelled);
        try
          if FromFile then
          begin
            var Path:=DataOrPath;
            if IsHTTPReference(Path) then
            begin
              var HTTP:=THTTPClient.Create;
              try
                HTTP.HandleRedirects:=False; HTTP.ConnectionTimeout:=5000; HTTP.ResponseTimeout:=15000;
                if DownloadProviderFile(HTTP,Path,IPTVCacheDirectory('ingest'),IsCancelled,Temp)<>200 then
                  raise EReadError.Create('Guide download failed');
              finally HTTP.Free; end;
              Path:=Temp;
            end;
            Count:=Store.ImportXMLTVFile(Scope,GuideID,Path,100);
            try RememberIPTVGuideSource(Scope,GuideID,DataOrPath,100);except end;
          end
          else
          begin
            var Stream:=TStringStream.Create(DataOrPath,TEncoding.UTF8);
            try Count:=Store.ImportXMLTV(Scope,GuideID,Stream,100); finally Stream.Free; end;
          end;
          var Stamp:=DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True);
          if ChannelID<>'' then Items:=Store.Query(Scope,ChannelID,Stamp-7*86400,Stamp+14*86400);
          Success:=True;
        finally Store.Free; end;
      except end;
      if (Temp<>'') and TFile.Exists(Temp) then TFile.Delete(Temp);
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Serial<>FGuideParseSerial) or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
        if not Success then
        begin PlayerMessage(IPTVText('The guide could not be imported. The previous guide was preserved.',
          'تعذر استيراد الدليل. احتُفظ بالدليل السابق.')); Exit; end;
        if FromFile then FGuideURL:=DataOrPath;
        if ChannelID<>'' then FGuide.ReplaceChannel(ChannelID,Items);
        FCoreStatus:=Format(IPTVText('Indexed %d programmes on disk.','تمت فهرسة %d برنامجًا على القرص.'),[Count]);
        UpdateChannelInfoPanel; UpdateFeaturedDetails;
        var Current:=SelectedChannel;
        if Visible and (Current<>nil) and (Current.FavoriteKey=Key) and
          PermitPolicyCategory(Scope,ChannelCategoryKey(Current)) then
        begin
          if Current.TvgId='' then Current.TvgId:=ChannelID;
          ShowChannelGuide(False);
        end;
      end));
    end);
  if Task=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
end;

procedure TFrmIPTV.RequestIndexedGuide(Channel:TIPTVChannel);
begin
  if (Channel=nil) or not ChannelPermitted(Channel) then Exit;
  var ID:=Channel.TvgId; if ID='' then ID:=Channel.ProviderID;
  if ID='' then Exit;
  var Scope:=CurrentSourceKey; var Key:=Scope+#0+ID;
  if (FIndexedGuideKey=Key) and (GetTickCount64<FIndexedGuideAfter) then Exit;
  FIndexedGuideKey:=Key;
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Generation:=FPreviewGeneration; var ItemKey:=Channel.FavoriteKey;
  var Work:=ScheduleIPTVTask('guide-query:'+THashSHA2.GetHashString(Key),tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Items:TArray<TProgramme>:=nil; var Success:=False;
      try
        var Store:=TEPGStore.Create(function:Boolean begin Result:=Cancel.Cancelled or not Alive(); end);
        try
          var Stamp:=DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True);
          Items:=Store.Query(Scope,ID,Stamp-7*86400,Stamp+14*86400); Success:=True;
        finally Store.Free; end;
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) or (FIndexedGuideKey<>Key) then Exit;
        if not Success then Exit;
        for var C in FChannels do if C.FavoriteKey=ItemKey then
        begin if C.TvgId='' then C.TvgId:=ID; Break; end;
        FGuide.ReplaceChannel(ID,Items);
        UpdateChannelInfoPanel; UpdateFeaturedDetails;
      end));
    end);
  if Work<>nil then FIndexedGuideAfter:=GetTickCount64+30000
  else FIndexedGuideAfter:=0;
end;
