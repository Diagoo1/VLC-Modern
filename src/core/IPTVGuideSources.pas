unit IPTVGuideSources;

interface

uses System.SysUtils;

// Stored only after a successful explicit/current-source XMLTV import. The
// optional DVR service refreshes these feeds only for its consented source IDs.
procedure RememberIPTVGuideSource(const Scope,GuideID,Address:string;Priority:Integer);
function RefreshSavedIPTVGuides(const Scope:string;const Cancel:TFunc<Boolean>;
  out ErrorCode:string):Integer;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.JSON, System.Hash,
  System.DateUtils, System.Math, System.RegularExpressions, System.Net.HttpClient,
  PlaylistSource, IPTVSecrets, IPTVCatalogSupport, IPTVEPGStore, IPTVXtream;

const MaximumState=128*1024;

function PathFor(const Scope:string):string;
begin
  if not TRegEx.IsMatch(Scope,'\A[0-9a-fA-F]{64}\z') then raise EArgumentException.Create('guide-source-invalid-scope');
  Result:=TPath.Combine(IPTVCacheDirectory('guide-sources-v1'),LowerCase(Scope)+'.state');
end;

function ReadState(const Path,Scope:string):TJSONObject;
begin
  Result:=nil;
  if TFile.Exists(Path) then
  begin
    if TFile.GetSize(Path)>MaximumState then raise EReadError.Create('guide-source-state-limit');
    var Bytes:=ProtectIPTVData(TFile.ReadAllBytes(Path),False,MaximumState);
    if (Length(Bytes)=0) and SetAsideLockedFile(Path) then Exit(ReadState(Path,Scope));
    var Root:=TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Bytes));
    if not (Root is TJSONObject) or (Root.GetValue<string>('format','')<>'vlc-guide-sources-1') or
      not SameText(Root.GetValue<string>('scope',''),Scope) or
      not (Root.FindValue('feeds') is TJSONArray) or (TJSONArray(Root.FindValue('feeds')).Count>8) then
    begin Root.Free;raise EReadError.Create('guide-source-state-invalid');end;
    try
      for var Feed in TJSONArray(Root.FindValue('feeds')) do
      begin
        if not (Feed is TJSONObject) or
          not TRegEx.IsMatch(Feed.GetValue<string>('id',''),'\A[A-Za-z0-9_.:-]{1,128}\z') or
          (Length(Feed.GetValue<string>('address',''))>16384) or
          TRegEx.IsMatch(Feed.GetValue<string>('address',''),'[\x00-\x1f\x7f]') then
          raise EReadError.Create('guide-source-feed-invalid');
      end;
      Result:=TJSONObject(Root);
    except Root.Free;raise;end;
  end
  else
  begin
    Result:=TJSONObject.Create;Result.AddPair('format','vlc-guide-sources-1');
    Result.AddPair('scope',Scope);Result.AddPair('feeds',TJSONArray.Create);
  end;
end;

procedure WriteState(const Path:string;Root:TJSONObject);
begin
  var Bytes:=ProtectIPTVData(TEncoding.UTF8.GetBytes(Root.ToJSON),True,MaximumState);
  if Length(Bytes)=0 then raise EWriteError.Create('guide-source-protection-failed');
  var Temp:=Path+'.tmp';
  try
    var Output:=TFileStream.Create(Temp,fmCreate);
    try Output.WriteBuffer(Bytes[0],Length(Bytes));if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    finally Output.Free;end;
    if not MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
  finally System.SysUtils.DeleteFile(Temp);end;
end;

procedure RememberIPTVGuideSource(const Scope,GuideID,Address:string;Priority:Integer);
begin
  if (Length(Address)>16384) or TRegEx.IsMatch(Address,'[\x00-\x1f\x7f]') or
    (not IsHTTPReference(Address) and not TPath.IsPathRooted(Address)) or
    not TRegEx.IsMatch(GuideID,'\A[A-Za-z0-9_.:-]{1,128}\z') then
    raise EArgumentException.Create('guide-source-invalid-address');
  var Path:=PathFor(Scope);TDirectory.CreateDirectory(ExtractFileDir(Path));
  var Lock:=CreateFile(PChar(Path+'.lock'),GENERIC_READ or GENERIC_WRITE,0,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
  if Lock=INVALID_HANDLE_VALUE then raise EWriteError.Create('guide-source-state-busy');
  try
    var Root:=ReadState(Path,Scope);
    try
      var Feeds:=TJSONArray(Root.FindValue('feeds'));var Row:TJSONObject:=nil;
      for var Feed in Feeds do if Feed.GetValue<string>('id','')=GuideID then begin Row:=TJSONObject(Feed);Break;end;
      if Row=nil then
      begin
        if Feeds.Count>=8 then raise EWriteError.Create('guide-source-count-limit');
        Row:=TJSONObject.Create;Feeds.AddElement(Row);Row.AddPair('id',GuideID);
      end;
      Row.RemovePair('address').Free;Row.RemovePair('priority').Free;Row.RemovePair('updated').Free;
      Row.AddPair('address',Address);Row.AddPair('priority',TJSONNumber.Create(EnsureRange(Priority,0,1000)));
      Row.AddPair('updated',IntToStr(DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True)));
      WriteState(Path,Root);
    finally Root.Free;end;
  finally CloseHandle(Lock);end;
end;

function RefreshSavedIPTVGuides(const Scope:string;const Cancel:TFunc<Boolean>;out ErrorCode:string):Integer;
begin
  Result:=0;ErrorCode:='';
  var Root:TJSONObject:=nil;
  try
    try
      Root:=ReadState(PathFor(Scope),Scope);
      for var Feed in TJSONArray(Root.FindValue('feeds')) do
      begin
        if Assigned(Cancel) and Cancel() then raise EAbort.Create('guide-refresh-cancelled');
        var Updated:=StrToInt64Def(Feed.GetValue<string>('updated',''),0);
        var NowUTC:=DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True);
        if (Updated>0) and (NowUTC-Updated<1800) then Continue;
        var Address:=Feed.GetValue<string>('address','');var ID:=Feed.GetValue<string>('id','');
        var Priority:=Feed.GetValue<Integer>('priority',100);var Temp:='';
        if (Length(Address)>16384) or TRegEx.IsMatch(Address,'[\x00-\x1f\x7f]') then
          raise EConvertError.Create('guide-source-invalid-address');
        try
          var Input:=Address;
          if IsHTTPReference(Address) then
          begin
            var HTTP:=THTTPClient.Create;
            try
              HTTP.HandleRedirects:=False;HTTP.ConnectionTimeout:=5000;HTTP.ResponseTimeout:=10000;
              if DownloadProviderFile(HTTP,Address,IPTVCacheDirectory('ingest'),Cancel,Temp)<>200 then
                raise EReadError.Create('guide-source-download-failed');
            finally HTTP.Free;end;
            Input:=Temp;
          end
          else if not TPath.IsPathRooted(Input) then raise EConvertError.Create('guide-source-invalid-path');
          var Store:=TEPGStore.Create(Cancel);
          try Inc(Result,Store.ImportXMLTVFile(Scope,ID,Input,Priority));finally Store.Free;end;
          RememberIPTVGuideSource(Scope,ID,Address,Priority);
        finally if Temp<>'' then System.SysUtils.DeleteFile(Temp);end;
      end;
    except
      on E:EAbort do ErrorCode:='guide-refresh-cancelled';
      on E:Exception do ErrorCode:='guide-refresh-failed';
    end;
  finally Root.Free;end;
end;

end.
