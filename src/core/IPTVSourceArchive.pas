unit IPTVSourceArchive;

interface

uses System.SysUtils, System.IniFiles, System.JSON, System.Generics.Collections;

type
  TSubscription = record
    Status: string;
    ExpiresUTC: Int64;
    AllowedConnections, ActiveConnections: Integer;
    AllowedOutputFormats:TArray<string>;
    ServerTimezone:string; ServerUTC:Int64;
    ServerOffsetKnown:Boolean; ServerOffsetMinutes:Integer;
    function DaysRemaining(UTCNow: Int64): Integer;
    class function FetchXtream(const Base, User, Secret: string; out Info: TSubscription): Integer; static;
    class function FromXtream(Reply: TJSONObject): TSubscription; static;
  end;

  // Portable identifiers only. Endpoint and login are rebound locally by the user.
  TSourceState = record
    SourceID, Kind, Origin: string;
    Favorites, HiddenCategories: TArray<string>;
    Progress, Remaining: TArray<TPair<string, Int64>>;
  end;

  // The live catalog supplies exact profile/item bindings. Unmatched legacy entries
  // stay in their original stores and cannot be assigned by a display-name match.
  TSourceItemBinding = record
    SourceID, ItemKey, LegacyFavoriteKey, HistoryKey: string;
  end;

  TSourceArchive = class
    class function FromSettings(Profiles, Player: TCustomIniFile;
      const Bindings: TArray<TSourceItemBinding>): TArray<TSourceState>; static;
    class procedure Save(const Path: string; const Sources: TArray<TSourceState>); static;
    class function Read(const Path: string): TArray<TSourceState>; static;
    class function Preview(const Current, Incoming: TArray<TSourceState>): TArray<string>; static;
    class procedure Restore(const Destination, Archive: string; const ReplaceIDs: TArray<string>); static;
  end;

implementation

uses System.Classes, System.IOUtils, System.Hash, Winapi.Windows,
  System.RegularExpressions, System.Math, System.Net.HttpClient, System.Net.URLClient, System.NetEncoding, IPTVProviders;

const
  MaxBytes = 8 * 1024 * 1024;

type
  TAccountResponse = class(TMemoryStream)
    function Write(const Buffer; Count: Longint): Longint; override;
  end;

function TAccountResponse.Write(const Buffer; Count: Longint): Longint;
begin
  if (Count < 0) or (Position + Count > 256 * 1024) then
    raise EStreamError.Create('Account response exceeds size limit');
  Result := inherited Write(Buffer,Count);
end;

class function TSubscription.FetchXtream(const Base, User, Secret: string;
  out Info: TSubscription): Integer;
begin
  Info := FromXtream(nil);
  Result := 0;
  var URI := TURI.Create(Base);
  if (URI.Host='') or (URI.Username<>'') or (URI.Password<>'') or
     (URI.Query<>'') or (URI.Fragment<>'') or
     not (SameText(URI.Scheme,'https') or SameText(URI.Scheme,'http')) then
    raise EArgumentException.Create('Invalid account endpoint');
  var HTTP := THTTPClient.Create;
  var Data := TAccountResponse.Create;
  try
    HTTP.HandleRedirects := False;
    HTTP.ConnectionTimeout := 5000;
    HTTP.ResponseTimeout := 8000;
    var Reply := HTTP.Get(Base.TrimRight(['/']) + '/player_api.php?username=' +
      TNetEncoding.URL.Encode(User) + '&password=' + TNetEncoding.URL.Encode(Secret),Data);
    Result := Reply.StatusCode;
    if Result <> 200 then Exit;
    var Bytes: UTF8String;
    SetString(Bytes, PAnsiChar(Data.Memory), Data.Size);
    var Root := TJSONObject.ParseJSONValue(UTF8ToString(Bytes));
    try
      if not (Root is TJSONObject) then raise EConvertError.Create('Invalid account response');
      Info := FromXtream(TJSONObject(Root));
    finally
      Root.Free;
    end;
  finally
    Data.Free;
    HTTP.Free;
  end;
end;

function TSubscription.DaysRemaining(UTCNow: Int64): Integer;
begin
  if (ExpiresUTC < 0) or (UTCNow < 0) then Exit(-1);
  if UTCNow >= ExpiresUTC then Exit(0);
  Result := Min(Int64(MaxInt), (ExpiresUTC - UTCNow + 86399) div 86400);
end;

class function TSubscription.FromXtream(Reply: TJSONObject): TSubscription;
  function Scalar(const Obj:TJSONValue; const Field:string):string;
  begin
    Result := '';
    if not (Obj is TJSONObject) then Exit;
    var Value := TJSONObject(Obj).GetValue(Field);
    if (Value is TJSONString) or (Value is TJSONNumber) then Result := Value.Value;
  end;
begin
  Result := Default(TSubscription);
  Result.ExpiresUTC := -1;
  Result.AllowedConnections := -1;
  Result.ActiveConnections := -1;
  if Reply = nil then Exit;
  var Info := Reply.GetValue('user_info');
  if not (Info is TJSONObject) then Exit;
  Result.Status := Scalar(Info,'status');
  var Expires := StrToInt64Def(Scalar(Info,'exp_date'), -1);
  if (Expires > 0) and (Expires <= 253402300799) then Result.ExpiresUTC := Expires;
  Result.AllowedConnections := Max(-1, StrToIntDef(Scalar(Info,'max_connections'), -1));
  Result.ActiveConnections := Max(-1, StrToIntDef(Scalar(Info,'active_cons'), -1));
  var Account:=ParseProviderAccount(Reply);
  Result.AllowedOutputFormats:=Account.AllowedOutputFormats;Result.ServerTimezone:=Account.Timezone;
  Result.ServerUTC:=Account.ServerUTC;Result.ServerOffsetKnown:=Account.ServerOffsetKnown;
  Result.ServerOffsetMinutes:=Account.ServerOffsetMinutes;
end;

function ProviderOrigin(const Value: string): string;
begin
  Result := '';
  if Value='' then Exit;
  try
    var URI := TURI.Create(Value);
    var Scheme := LowerCase(URI.Scheme);
    if ((Scheme <> 'https') and (Scheme <> 'http')) or (URI.Host='') or
       (URI.Username<>'') or (URI.Password<>'') then Exit;
    var Host := LowerCase(URI.Host);
    if Host.Contains(':') and not Host.StartsWith('[') then Host := '[' + Host + ']';
    Result := Scheme + '://' + Host;
    if (URI.Port > 0) and not (((Scheme='https') and (URI.Port=443)) or
       ((Scheme='http') and (URI.Port=80))) then Result := Result + ':' + IntToStr(URI.Port);
  except
    Result := '';
  end;
end;

procedure CheckID(const ID: string);
begin
  if not TRegEx.IsMatch(ID,'\A[a-fA-F0-9]{64}\z') then
    raise EConvertError.Create('Expected a scoped SHA-256 identifier');
end;

function IDsAsJSON(const IDs: TArray<string>): TJSONArray;
begin
  Result := TJSONArray.Create;
  try
    for var ID in IDs do
    begin
      CheckID(ID);
      Result.Add(ID);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function ReadIDs(Row: TJSONObject; const Name: string): TArray<string>;
begin
  var Items := Row.GetValue<TJSONArray>(Name);
  SetLength(Result,Items.Count);
  for var I := 0 to High(Result) do
  begin
    Result[I] := Items.Items[I].Value;
    CheckID(Result[I]);
  end;
end;

procedure CheckKind(const Kind: string);
begin
  if not ((Kind='Xtream') or (Kind='StalkerMac') or (Kind='M3UUrl') or (Kind='LocalFile') or
    (Kind='Demo')) then raise EConvertError.Create('Unknown source type');
end;

class function TSourceArchive.FromSettings(Profiles, Player: TCustomIniFile;
  const Bindings: TArray<TSourceItemBinding>): TArray<TSourceState>;
begin
  Result := nil;
  var Names := TStringList.Create;
  var Slots := TDictionary<string,Integer>.Create;
  var FavoriteOwners := TDictionary<string,string>.Create;
  var PositionOwners := TDictionary<string,string>.Create;
  try
    Profiles.ReadSection('Profiles',Names);
    for var Name in Names do
    begin
      if not TRegEx.IsMatch(Name,'\A[a-fA-F0-9]{64}\z') then Continue;
      var Source := Default(TSourceState);
      Source.SourceID := LowerCase(Name);
      Source.Kind := Profiles.ReadString('Profile_'+Name,'Type','');
      CheckKind(Source.Kind);
      if Source.Kind <> 'LocalFile' then
        Source.Origin := ProviderOrigin(Profiles.ReadString('Profile_'+Name,'ServerUrl',''));
      Slots.Add(Source.SourceID,Length(Result));
      Result := Result + [Source];
    end;
    for var Binding in Bindings do
    begin
      CheckID(Binding.ItemKey);
      CheckID(Binding.SourceID);
      var Owner := LowerCase(Binding.SourceID) + '/' + LowerCase(Binding.ItemKey);
      var Known: string;
      if Binding.LegacyFavoriteKey <> '' then
      begin
        if FavoriteOwners.TryGetValue(Binding.LegacyFavoriteKey,Known) and (Known <> Owner) then
          FavoriteOwners[Binding.LegacyFavoriteKey] := ''
        else FavoriteOwners.AddOrSetValue(Binding.LegacyFavoriteKey,Owner);
      end;
      if Binding.HistoryKey <> '' then
      begin
        if PositionOwners.TryGetValue(Binding.HistoryKey,Known) and (Known <> Owner) then
          PositionOwners[Binding.HistoryKey] := ''
        else PositionOwners.AddOrSetValue(Binding.HistoryKey,Owner);
      end;
    end;
    for var Binding in Bindings do
    begin
      var Slot: Integer;
      if not Slots.TryGetValue(LowerCase(Binding.SourceID),Slot) then Continue;
      CheckID(Binding.SourceID);
      var Owner := LowerCase(Binding.SourceID) + '/' + LowerCase(Binding.ItemKey);
      var Known: string;
      var Favorite := False;
      if Player.ValueExists('SourceFavoritesV1',Binding.ItemKey) then
        Favorite := Player.ReadString('SourceFavoritesV1',Binding.ItemKey,'0')='1'
      else Favorite := FavoriteOwners.TryGetValue(Binding.LegacyFavoriteKey,Known) and (Known=Owner)
         and Profiles.ValueExists('Favorites',Binding.LegacyFavoriteKey);
      if Favorite then Result[Slot].Favorites := Result[Slot].Favorites+[Binding.ItemKey];
      // The scoped key is authoritative after migration. Only use a legacy
      // key when the binding table proves that exactly one source owns it.
      var PositionKey := '';
      if Player.ValueExists('WatchPosition',Binding.ItemKey) then PositionKey := Binding.ItemKey
      else if PositionOwners.TryGetValue(Binding.HistoryKey,Known) and (Known=Owner) then
        PositionKey := Binding.HistoryKey;
      if PositionKey<>'' then
      begin
        var Milliseconds := StrToInt64Def(Player.ReadString('WatchPosition',PositionKey,''),-1);
        if Milliseconds >= 0 then
        begin
          Result[Slot].Progress := Result[Slot].Progress +
            [TPair<string,Int64>.Create(Binding.ItemKey,Milliseconds)];
          var Rest := StrToInt64Def(Player.ReadString('WatchRemaining',PositionKey,''),-1);
          if Rest>=0 then Result[Slot].Remaining := Result[Slot].Remaining +
            [TPair<string,Int64>.Create(Binding.ItemKey,Rest)];
        end;
      end;
    end;
  finally
    PositionOwners.Free;
    FavoriteOwners.Free;
    Slots.Free;
    Names.Free;
  end;
end;

class procedure TSourceArchive.Save(const Path: string; const Sources: TArray<TSourceState>);
begin
  var Root := TJSONObject.Create;
  var Seen := TDictionary<string, Boolean>.Create;
  try
    var Rows := TJSONArray.Create;
    Root.AddPair('sources',Rows);
    for var Source in Sources do
    begin
      CheckID(Source.SourceID);
      CheckKind(Source.Kind);
      Seen.Add(LowerCase(Source.SourceID), True);
      var Row := TJSONObject.Create;
      Rows.AddElement(Row);
      Row.AddPair('id',LowerCase(Source.SourceID));
      Row.AddPair('kind',Source.Kind);
      Row.AddPair('origin',ProviderOrigin(Source.Origin));
      Row.AddPair('favorites',IDsAsJSON(Source.Favorites));
      Row.AddPair('hidden',IDsAsJSON(Source.HiddenCategories));
      var Remaining := TJSONObject.Create;
      Row.AddPair('remaining',Remaining);
      for var Entry in Source.Remaining do
      begin
        CheckID(Entry.Key);
        if Entry.Value<0 then raise EConvertError.Create('Invalid remaining time');
        Remaining.AddPair(Entry.Key,TJSONNumber.Create(Entry.Value));
      end;
      var Positions := TJSONObject.Create;
      Row.AddPair('positions',Positions);
      for var Entry in Source.Progress do
      begin
        CheckID(Entry.Key);
        if Entry.Value < 0 then raise EConvertError.Create('Invalid position');
        Positions.AddPair(Entry.Key,TJSONNumber.Create(Entry.Value));
      end;
    end;
    Root.AddPair('format','vlc-iptv-archive-v1');
    Root.AddPair('hash',THashSHA2.GetHashString(Rows.ToJSON));
    var Bytes := TEncoding.UTF8.GetBytes(Root.ToJSON);
    if Length(Bytes)>MaxBytes then raise EConvertError.Create('Archive size limit');
    var Temp := Path + TGUID.NewGuid.ToString + '.tmp';
    try
      TFile.WriteAllBytes(Temp,Bytes);
      if not MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_WRITE_THROUGH or MOVEFILE_REPLACE_EXISTING) then
        RaiseLastOSError;
    finally
      if TFile.Exists(Temp) then TFile.Delete(Temp);
    end;
  finally
    Seen.Free;
    Root.Free;
  end;
end;

class function TSourceArchive.Read(const Path: string): TArray<TSourceState>;
begin
  var Input := TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  var Bytes: TBytes;
  try
    if Input.Size>MaxBytes then raise EConvertError.Create('Archive size limit');
    SetLength(Bytes, Input.Size);
    if Length(Bytes)>0 then Input.ReadBuffer(Bytes[0],Length(Bytes));
  finally
    Input.Free;
  end;
  var Value := TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Bytes));
  var Seen := TDictionary<string,Boolean>.Create;
  try
    if not (Value is TJSONObject) or (Value.GetValue<string>('format','') <> 'vlc-iptv-archive-v1') then
      raise EConvertError.Create('Invalid archive format');
    var Rows := Value.GetValue<TJSONArray>('sources');
    if THashSHA2.GetHashString(Rows.ToJSON) <> Value.GetValue<string>('hash','') then
      raise EConvertError.Create('Archive checksum mismatch');
    SetLength(Result, Rows.Count);
    for var I := 0 to High(Result) do
    begin
      var Row := Rows.Items[I] as TJSONObject;
      Result[I].SourceID := LowerCase(Row.GetValue<string>('id'));
      CheckID(Result[I].SourceID);
      Seen.Add(Result[I].SourceID, True);
      Result[I].Kind := Row.GetValue<string>('kind');
      CheckKind(Result[I].Kind);
      Result[I].Origin := Row.GetValue<string>('origin','');
      if Result[I].Origin <> ProviderOrigin(Result[I].Origin) then
        raise EConvertError.Create('Unsafe provider origin');
      Result[I].Favorites := ReadIDs(Row,'favorites');
      Result[I].HiddenCategories := ReadIDs(Row,'hidden');
      var Pos := Row.GetValue<TJSONObject>('positions');
      SetLength(Result[I].Progress,Pos.Count);
      for var J := 0 to Pos.Count-1 do
      begin
        var Key := Pos.Pairs[J].JsonString.Value;
        CheckID(Key);
        var N := StrToInt64(Pos.Pairs[J].JsonValue.Value);
        if N < 0 then raise EConvertError.Create('Invalid position');
        Result[I].Progress[J] := TPair<string,Int64>.Create(Key,N);
      end;
      var Rest := Row.FindValue('remaining');
      if Rest is TJSONObject then
      begin
        SetLength(Result[I].Remaining,TJSONObject(Rest).Count);
        for var J:=0 to TJSONObject(Rest).Count-1 do
        begin
          var Pair:=TJSONObject(Rest).Pairs[J];
          var Key := Pair.JsonString.Value; CheckID(Key);
          var N := StrToInt64(Pair.JsonValue.Value);
          if N<0 then raise EConvertError.Create('Invalid remaining time');
          Result[I].Remaining[J] := TPair<string,Int64>.Create(Key,N);
        end;
      end;
    end;
  finally
    Seen.Free;
    Value.Free;
  end;
end;

class function TSourceArchive.Preview(const Current, Incoming: TArray<TSourceState>): TArray<string>;
begin
  Result := nil;
  var Seen := TDictionary<string,Boolean>.Create;
  try
    for var Item in Current do Seen.AddOrSetValue(Item.SourceID, True);
    for var Item in Incoming do
      if Seen.ContainsKey(Item.SourceID) then Result := Result + [Item.SourceID];
  finally
    Seen.Free;
  end;
end;

class procedure TSourceArchive.Restore(const Destination, Archive: string; const ReplaceIDs: TArray<string>);
begin
  if SameFileName(ExpandFileName(Destination),ExpandFileName(Archive)) then
    raise EArgumentException.Create('Restore destination must be distinct');
  var Incoming := Read(Archive);
  var Current: TArray<TSourceState> := nil;
  if TFile.Exists(Destination) then Current := Read(Destination);
  var Slots := TDictionary<string,Integer>.Create;
  var Replace := TDictionary<string,Boolean>.Create;
  try
    for var I := 0 to High(Current) do Slots.Add(Current[I].SourceID,I);
    for var ID in ReplaceIDs do Replace.AddOrSetValue(LowerCase(ID),True);
    for var Source in Incoming do
    begin
      var Slot: Integer;
      if Slots.TryGetValue(Source.SourceID,Slot) then
      begin
        if Replace.ContainsKey(Source.SourceID) then Current[Slot] := Source;
      end
      else Current := Current + [Source];
    end;
    if TFile.Exists(Destination) then Save(Destination+'.rollback',Read(Destination));
    Save(Destination,Current);
  finally
    Slots.Free;
    Replace.Free;
  end;
end;

end.

