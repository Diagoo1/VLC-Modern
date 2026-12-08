procedure TFrmMain.LoadAutomaticEpisodeMarkers(const Path:string;Request:Cardinal);
begin
  if FAutomaticSegmentLoad<>nil then FAutomaticSegmentLoad.Cancel;
  FAutomaticSegmentLoad:=nil;
  if (Path='') or Path.Contains('://') or (LocalSeriesKey(Path)='') then Exit;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  FAutomaticSegmentLoad:=ScheduleIPTVTask('closure:episode-markers',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Key:string;var Size,Modified:Int64;var Rule:TSeriesSkipRule;
      if Cancel.Cancelled or not Alive() or
        not ReadMediaFileIdentity(Path,Key,Size,Modified) then Exit;
      if not ReadDetectedEpisodeSegments(Key,Rule) or Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Request<>FPlatformRequest) or
            not SameText(Path,FCurrentFile) or (Key<>FLocalPlaybackKey) then Exit;
          // An explicit manual series rule always takes precedence.
          if (FSeriesSkip.IntroEndMS=0) and (FSeriesSkip.OutroDurationMS=0) then
            FSeriesSkip:=Rule;
        end));
    end);
end;

procedure TFrmMain.AnalyzeEpisodeMarkers;
begin
  if FAutomaticSegmentTask<>nil then
  begin
    FAutomaticSegmentTask.Cancel;FAutomaticSegmentTask:=nil;
    ShowOSD('Episode analysis cancellation requested.');Exit;
  end;
  if (FCurrentFile='') or (LocalSeriesKey(FCurrentFile)='') then
  begin ShowOSD('Open a named local series episode first.');Exit;end;
  var Choice:=PlayerChooseSubtitle(['Compare this episode with two others in the same folder',
    'Clear the automatic markers for this episode'],'Automatic intro and ending detection');
  if FClosing or (Choice<0) then Exit;
  var Path:=FCurrentFile;var Request:=FPlatformRequest;var Alive: TFunc<Boolean> := FPremiumAlive;
  FAutomaticSegmentTask:=ScheduleIPTVTask('closure:episode-analysis',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Saved:=False;var ResultText:string;var Episodes:TArray<TDetectedEpisodeSegments>:=nil;
      try
        var IsCancelled:TFunc<Boolean>:=function:Boolean begin Result:=Cancel.Cancelled or not Alive();end;
        if Choice=1 then
        begin
          var Key:string;var Size,Modified:Int64;
          if ReadMediaFileIdentity(Path,Key,Size,Modified) and not IsCancelled() then
          begin DeleteDetectedEpisodeSegments(Key);Saved:=True;ResultText:='Automatic markers cleared for this episode.';end
          else ResultText:='The episode identity could not be read.';
        end
        else if DetectSeriesSegments(Path,IsCancelled,Episodes,ResultText) then
        begin
          StoreDetectedEpisodeSegments(Episodes,IsCancelled);Saved:=True;
          ResultText:=Format('Compared three episodes; saved matching ranges (%d%% agreement). Cold openings and post-credit scenes are preserved.',
            [Episodes[0].Confidence div 10]);
        end;
      except on E:Exception do ResultText:='Episode analysis: '+RedactIPTVDiagnostic(E.Message);end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled then Exit;
          FAutomaticSegmentTask:=nil;
          if (Request=FPlatformRequest) and SameText(Path,FCurrentFile) then
          begin
            if (Choice=1) and Saved then FSeriesSkip:=ReadSeriesSkipRule(FSeriesSkipKey)
            else if Saved and (Length(Episodes)>0) and (Episodes[0].FileKey=FLocalPlaybackKey) then
            begin
              var Manual:=ReadSeriesSkipRule(FSeriesSkipKey);
              if (Manual.IntroEndMS=0) and (Manual.OutroDurationMS=0) then
              begin FSeriesSkip:=Episodes[0].Rule;FOpeningSkipped:=False;FEndingSkipped:=False;end;
            end;
          end;
          ShowOSD(ResultText);
        end));
    end);
  if FAutomaticSegmentTask=nil then ShowOSD('Episode analysis could not be queued.')
  else ShowOSD('Episode analysis is running in the background. Choose this action again to cancel.');
end;
