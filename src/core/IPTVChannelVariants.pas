unit IPTVChannelVariants;

interface

uses System.SysUtils, IPTVLibraryDB;

type
  TChannelVariantGroup=record
    Key,Title:string;
    Verified:Boolean;
    Variants:TArray<TLibraryEntry>;
  end;

// Bounded page/group projection. Only explicit verified live-channel identity
// joins variants. Similar names, shared logos, and tvg-id strings do not.
function GroupIPTVChannelVariants(const Entries:TArray<TLibraryEntry>;
  const AllowedNow:TFunc<TLibraryEntry,Boolean>):TArray<TChannelVariantGroup>;

implementation

uses System.Generics.Collections, System.Hash;

function GroupIPTVChannelVariants(const Entries:TArray<TLibraryEntry>;
  const AllowedNow:TFunc<TLibraryEntry,Boolean>):TArray<TChannelVariantGroup>;
begin
  Result:=nil;
  if (Length(Entries)>2000) or not Assigned(AllowedNow) then Exit;
  var Groups:=TList<TChannelVariantGroup>.Create;
  var Index:=TDictionary<string,Integer>.Create;
  var Seen:=TDictionary<string,Boolean>.Create;
  try
    for var Entry in Entries do
    begin
      if Entry.Missing or (Entry.Kind<>'Live TV') or (Entry.SourceKey='') or (Entry.ItemKey='') then Continue;
      var Allowed:=False;try Allowed:=AllowedNow(Entry);except Allowed:=False;end;
      if not Allowed then Continue;
      var Identity:=THashSHA2.GetHashString(Entry.SourceKey+#0+Entry.ItemKey);
      if Seen.ContainsKey(Identity) then Continue;
      Seen.Add(Identity,True);
      var Confidence:Integer;var Canonical:=CanonicalContentKey(Entry,Confidence);
      var Verified:=(Confidence>=2) and (Canonical<>'');
      var Key:='item:'+Identity;
      if Verified then Key:='verified:'+Canonical;
      // Do not collapse audio-only and television variants even if a manual
      // identity map accidentally joins their identifiers.
      if Entry.Radio then Key:=Key+':radio' else Key:=Key+':tv';
      var At:Integer;
      if Index.TryGetValue(Key,At) then
      begin
        var Group:=Groups[At];
        if Length(Group.Variants)<32 then
        begin Group.Variants:=Group.Variants+[Entry];Groups[At]:=Group;end
        else
        begin
          // Bound each chooser without dropping a channel from the page.
          var Extra:=Default(TChannelVariantGroup);
          Extra.Key:=Key+':overflow:'+Identity;Extra.Title:=Entry.Title;
          Extra.Verified:=Verified;Extra.Variants:=[Entry];Groups.Add(Extra);
        end;
      end
      else
      begin
        var Group:=Default(TChannelVariantGroup);
        Group.Key:=Key;Group.Title:=Entry.Title;Group.Verified:=Verified;
        Group.Variants:=[Entry];Index.Add(Key,Groups.Count);Groups.Add(Group);
      end;
    end;
    Result:=Groups.ToArray;
  finally Seen.Free;Index.Free;Groups.Free;end;
end;

end.
