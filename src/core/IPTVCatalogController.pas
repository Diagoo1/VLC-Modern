unit IPTVCatalogController;

interface

uses System.SysUtils, IPTVLibraryDB, IPTVTaskScheduler;

// The controller owns no form or control. Queries run on the bounded scheduler;
// delivery runs on the main thread only while the caller's lifetime is valid.
function RequestCatalogPage(const TaskKey:string; const Request:TLibraryCatalogQuery;
  const Alive:TFunc<Boolean>; const Deliver:TProc<TLibraryCatalogPage>):IIPTVCancelToken;
function RequestCatalogCount(const TaskKey:string; const Request:TLibraryCatalogQuery;
  const Alive:TFunc<Boolean>; const Deliver:TProc<TLibraryCatalogCount,string>):IIPTVCancelToken;
function RequestCatalogCategories(const TaskKey,Scope:string;
  const Alive:TFunc<Boolean>; const Deliver:TProc<TArray<TLibraryCategory>,Boolean,string>;
  const SettingsPath:string=''; const ProfileID:string=''):IIPTVCancelToken;

implementation

uses System.Classes, IPTVSubsystem, IPTVLibraryServices, SettingsStore;

const CatalogEstimateLimit = 1000;

function RequestCatalogPage(const TaskKey:string; const Request:TLibraryCatalogQuery;
  const Alive:TFunc<Boolean>; const Deliver:TProc<TLibraryCatalogPage>):IIPTVCancelToken;
begin
  Result:=ScheduleIPTVTask(TaskKey,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Answer:=Default(TLibraryCatalogPage);
      try
        if not IPTVSubsystemReady then raise EInvalidOperation.Create('IPTV is unavailable');
        var DB:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try Answer:=DB.CatalogPage(Request); finally DB.Free; end;
      except Answer.ErrorText:='The catalog page is temporarily unavailable.'; end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Cancel.Cancelled and Assigned(Alive) and Alive() and Assigned(Deliver) then Deliver(Answer);
      end));
    end);
end;

function RequestCatalogCount(const TaskKey:string; const Request:TLibraryCatalogQuery;
  const Alive:TFunc<Boolean>; const Deliver:TProc<TLibraryCatalogCount,string>):IIPTVCancelToken;
begin
  Result:=ScheduleIPTVTask(TaskKey,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Answer:=Default(TLibraryCatalogCount); Answer.TotalCount:=-1;
      var ErrorText:='';
      try
        if not IPTVSubsystemReady then raise EInvalidOperation.Create('IPTV is unavailable');
        var DB:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try
          // Broad matches: publish a capped estimate ("1,000+") at once so the
          // first page is not held behind a full count, then the exact count.
          Answer:=DB.CatalogCount(Request,CatalogEstimateLimit);
          if Answer.Estimated then
          begin
            var Estimate:=Answer;
            TThread.Queue(nil,TThreadProcedure(procedure
            begin
              if not Cancel.Cancelled and Assigned(Alive) and Alive() and Assigned(Deliver) then Deliver(Estimate,'');
            end));
            if Cancel.Cancelled then Exit;
            Answer:=DB.CatalogCount(Request);
          end;
        finally DB.Free; end;
      except ErrorText:='The catalog count is temporarily unavailable.'; end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Cancel.Cancelled and Assigned(Alive) and Alive() and Assigned(Deliver) then Deliver(Answer,ErrorText);
      end));
    end);
end;

function RequestCatalogCategories(const TaskKey,Scope:string;
  const Alive:TFunc<Boolean>; const Deliver:TProc<TArray<TLibraryCategory>,Boolean,string>;
  const SettingsPath,ProfileID:string):IIPTVCancelToken;
begin
  Result:=ScheduleIPTVTask(TaskKey,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Answer:TArray<TLibraryCategory>:=nil; var ErrorText:=''; var Complete:=False;
      try
        if not IPTVSubsystemReady then raise EInvalidOperation.Create('IPTV is unavailable');
        if (SettingsPath<>'') and (ProfileID<>'') then
        begin
          var Settings:=TAppSettings.Create(SettingsPath);
          try TLibraryIndex.ImportLegacyHistory(Settings,ProfileID); finally Settings.Free; end;
        end;
        var DB:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try
          DB.Connection.BeginRead;
          try
            Answer:=DB.CategoryCounts(Scope,''); Complete:=DB.SourceTitlesComplete(Scope);
            DB.Connection.Commit;
          except DB.Connection.Rollback; raise; end;
        finally DB.Free; end;
      except ErrorText:='The category counts are temporarily unavailable.'; end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Cancel.Cancelled and Assigned(Alive) and Alive() and Assigned(Deliver) then Deliver(Answer,Complete,ErrorText);
      end));
    end);
end;

end.
