procedure TFrmIPTV.RequestSubscription(const OnResult:TProc<TSubscription,Integer>);
begin
  if not Assigned(OnResult) then Exit;
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Scope := CurrentSourceKey;
  var Source := FLastM3USource; var Native := FXtreamTyped;
  var Task := ScheduleIPTVTask('provider-account:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Info := TSubscription.FromXtream(nil); var Status := 0;
      try
        var Connection:TProviderConnection;
        if Native and TryParseXtreamSource(Source,Connection) and not Cancel.Cancelled then
        begin
          var HTTP := THTTPClient.Create;
          try
            HTTP.ConnectionTimeout := 5000; HTTP.ResponseTimeout := 10000;
            var Account:TProviderAccount;
            case FetchXtreamAccount(HTTP,Connection,Account) of
              xrOK:
                begin
                  Status := 200;
                  Info.Status := Account.Status;
                  if Account.ExpiresUTC>0 then Info.ExpiresUTC := Account.ExpiresUTC;
                  Info.ActiveConnections := Account.ActiveConnections;
                  Info.AllowedConnections := Account.MaximumConnections;
                  Info.AllowedOutputFormats := Copy(Account.AllowedOutputFormats);
                  Info.ServerTimezone := Account.Timezone; Info.ServerUTC := Account.ServerUTC;
                  Info.ServerOffsetKnown := Account.ServerOffsetKnown;
                  Info.ServerOffsetMinutes := Account.ServerOffsetMinutes;
                  // Account data never silently increases the configured quota.
                end;
              xrUnauthorized: Status := 401;
              xrUnsupported: Status := 404;
              xrInvalid: Status := 422;
            end;
          finally HTTP.Free; end;
        end;
      except Status := 0; end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if Alive() and (Scope=CurrentSourceKey) and not Cancel.Cancelled then OnResult(Info,Status);
      end));
    end);
  if Task=nil then OnResult(TSubscription.FromXtream(nil),503);
end;

function TFrmIPTV.VerifiedLibraryScopes:TArray<string>;
begin Result:=SavedLibraryScopes; end;

procedure TFrmIPTV.PollSubscriptionHealth;
begin
  if FClosingForm or not Visible or not FXtreamTyped then Exit;
  var Scope:=CurrentSourceKey;
  if FSubscriptionMonitor=nil then FSubscriptionMonitor:=TIPTVSubscriptionMonitor.Create;
  if not FSubscriptionMonitor.ShouldRefresh(Scope,GetTickCount64) then Exit;
  RequestSubscription(procedure(Info:TSubscription;Status:Integer)
    begin
      if FClosingForm or (Scope<>CurrentSourceKey) or (FSubscriptionMonitor=nil) then Exit;
      var Notice:TSubscriptionNotice;
      if FSubscriptionMonitor.Observe(Scope,Info,Status,DateTimeToUnix(Now,False),GetTickCount64,Notice) then
      begin
        case Notice.Health of
          shExpiring: FCoreStatus:=Format('Subscription expires in %d day(s).',[Notice.DaysRemaining]);
          shExpired: FCoreStatus:='The current provider subscription has expired.';
          shUnauthorized: FCoreStatus:='The provider rejected account access. Check this source account.';
        else Exit;
        end;
        PlayerMessage(FCoreStatus);
      end;
    end);
end;
