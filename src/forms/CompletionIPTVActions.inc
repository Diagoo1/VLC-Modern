procedure TFrmMain.TrackIndexedIPTVPlayback(const Entry:TLibraryEntry);
begin
  if FIPTVFailover=nil then FIPTVFailover:=TIPTVFailoverSession.Create;
  var Expected:=Entry.SourceKey+#0+Entry.ItemKey;
  if (FIPTVExpectedAutoItem<>Expected) or not FIPTVFailover.CanContinueWith(Entry) then
    FIPTVFailover.BeginSession(Entry,3);
  FIPTVExpectedAutoItem:='';
  FIPTVTrackedEntry:=Entry; FIPTVTrackingDispatch:=True;
end;

function TFrmMain.TryAutomaticIPTVFailover:Boolean;
begin
  Result:=False;
  if FClosing or FIPTVFailoverPending or (FIPTVFailover=nil) or not FIPTVFailover.Active or
    (FIPTVTrackedEntry.ItemKey='') or not Assigned(FrmIPTV) or
    (FTimeShiftSession<>nil) or (FTimeShiftDraining<>nil) then Exit;
  var Entry:=FIPTVTrackedEntry; var Scopes:=FrmIPTV.VerifiedLibraryScopes;
  var Profile:=IPTVActiveProfile; var Alive: TFunc<Boolean> := FPremiumAlive;
  // Stop native input first. A failed source never occupies a connection while
  // a candidate is resolved/opened. The timeshift drain has its separate gate.
  FIPTVFailoverStopping:=True;
  try mnuStopClick(nil); finally FIPTVFailoverStopping:=False; end;
  var Request:=FPlatformRequest;
  Inc(FIPTVFailoverSerial); var Serial:=FIPTVFailoverSerial;
  FIPTVFailoverPending:=True;
  FIPTVFailoverTask:=ScheduleIPTVTask('playback:verified-failover:'+TGUID.NewGuid.ToString,tpPlayback,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Candidates:TArray<TLibraryEntry>:=nil;
      try Candidates:=TLibraryIndex.Alternatives(Entry,Scopes,True); except end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Serial<>FIPTVFailoverSerial) then Exit;
          if (Request<>FPlatformRequest) or (Profile<>IPTVActiveProfile) or not Assigned(FrmIPTV) then
          begin FIPTVFailoverPending:=False; FIPTVExpectedAutoItem:=''; Exit; end;
          var Selected:TLibraryEntry; var Reason:string;
          if (FIPTVFailover=nil) or not FIPTVFailover.ChooseNext(Candidates,
            function(Candidate:TLibraryEntry):Boolean
            begin Result:=FrmIPTV.PermitPolicyCategory(Candidate.SourceKey,Candidate.CategoryKey); end,
            Selected,Reason) then
          begin
            FIPTVFailoverPending:=False;
            ShowOSD('Recovery stopped: no further permitted alternative has a verified matching content identity.');
            Exit;
          end;
          FIPTVExpectedAutoItem:=Selected.SourceKey+#0+Selected.ItemKey;
          ShowOSD('Opening a verified alternative for the same content...');
          FrmIPTV.OpenIndexedLibraryEntry(Selected,
            function:Boolean
            begin Result:=Alive() and (Request=FPlatformRequest) and (Profile=IPTVActiveProfile); end,
            procedure(Dispatched:Boolean)
            begin
              if not Alive() or (Serial<>FIPTVFailoverSerial) then Exit;
              FIPTVFailoverPending:=False;
              if not Dispatched and (Request=FPlatformRequest) then
              begin
                FIPTVExpectedAutoItem:='';
                if not TryAutomaticIPTVFailover then
                  ShowOSD('The verified alternative could not be opened.');
              end;
            end);
        end));
    end);
  Result:=FIPTVFailoverTask<>nil;
  if not Result then FIPTVFailoverPending:=False;
end;
