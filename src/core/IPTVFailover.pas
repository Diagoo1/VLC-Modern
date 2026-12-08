unit IPTVFailover;

interface

uses System.SysUtils, IPTVLibraryDB;

type
  // This controller owns identity and retry history only. It never opens a
  // stream, resolves a locator, acquires a lease, or holds a form reference.
  // The caller stops the old input before dispatching Selected through the
  // normal, freshly policy-checked playback path.
  TIPTVFailoverSession = class
  private
    FCanonical, FKind: string;
    FVisited: TArray<string>;
    FMaximum, FSwitches: Integer;
    FActive: Boolean;
    FRadio:Boolean;
    function WasVisited(const Entry:TLibraryEntry):Boolean;
  public
    procedure BeginSession(const Initial:TLibraryEntry; MaximumAlternatives:Integer=3);
    procedure Reset;
    function CanContinueWith(const Entry:TLibraryEntry):Boolean;
    function ChooseNext(const Candidates:TArray<TLibraryEntry>;
      const AllowedNow:TFunc<TLibraryEntry,Boolean>; out Selected:TLibraryEntry;
      out ReasonCode:string):Boolean;
    property Active:Boolean read FActive;
    property Switches:Integer read FSwitches;
  end;

implementation

uses System.Hash, System.Math;

function EntryIdentity(const Entry:TLibraryEntry):string;
begin
  Result:=THashSHA2.GetHashString(Entry.SourceKey+#0+Entry.ItemKey);
end;

procedure TIPTVFailoverSession.Reset;
begin
  FCanonical:='';FKind:='';FVisited:=nil;FMaximum:=0;FSwitches:=0;FActive:=False;FRadio:=False;
end;

procedure TIPTVFailoverSession.BeginSession(const Initial:TLibraryEntry;
  MaximumAlternatives:Integer);
begin
  Reset;
  var Confidence:Integer;
  var Identity:=CanonicalContentKey(Initial,Confidence);
  if (Confidence<2) or (Identity='') or Initial.Missing or
    (Initial.SourceKey='') or (Initial.ItemKey='') or
    (Length(Initial.SourceKey)>256) or (Length(Initial.ItemKey)>2048) or
    not ((Initial.Kind='Live TV') or (Initial.Kind='Movies / VOD') or
      (Initial.Kind='Episode')) then Exit;
  FCanonical:=Identity;FKind:=Initial.Kind;FRadio:=Initial.Radio;
  FMaximum:=EnsureRange(MaximumAlternatives,1,8);
  FVisited:=[EntryIdentity(Initial)];FActive:=True;
end;

function TIPTVFailoverSession.CanContinueWith(const Entry:TLibraryEntry):Boolean;
begin
  var Confidence:Integer;var Identity:=CanonicalContentKey(Entry,Confidence);
  Result:=FActive and not Entry.Missing and (Confidence>=2) and
    (Identity=FCanonical) and (Entry.Kind=FKind) and (Entry.Radio=FRadio) and (Entry.SourceKey<>'') and
    (Entry.ItemKey<>'') and (Length(Entry.SourceKey)<=256) and
    (Length(Entry.ItemKey)<=2048);
end;

function TIPTVFailoverSession.WasVisited(const Entry:TLibraryEntry):Boolean;
begin
  var Key:=EntryIdentity(Entry);
  for var Previous in FVisited do if Previous=Key then Exit(True);
  Result:=False;
end;

function TIPTVFailoverSession.ChooseNext(const Candidates:TArray<TLibraryEntry>;
  const AllowedNow:TFunc<TLibraryEntry,Boolean>;out Selected:TLibraryEntry;
  out ReasonCode:string):Boolean;
begin
  Result:=False;Selected:=Default(TLibraryEntry);ReasonCode:='';
  if not FActive then begin ReasonCode:='failover-identity-unverified';Exit;end;
  if not Assigned(AllowedNow) then begin ReasonCode:='failover-policy-required';Exit;end;
  if FSwitches>=FMaximum then begin ReasonCode:='failover-budget-exhausted';Exit;end;
  if Length(Candidates)>32 then begin ReasonCode:='failover-candidate-limit';Exit;end;
  for var Candidate in Candidates do
  begin
    if not CanContinueWith(Candidate) or WasVisited(Candidate) then Continue;
    // A title match, stale cached authorization, or a caller's manual fallback
    // list never promotes a candidate to a verified automatic alternative.
    var Allowed:=False;
    try Allowed:=AllowedNow(Candidate);except Allowed:=False;end;
    if not Allowed then Continue;
    // Consume before asynchronous dispatch. A failed resolver or a stale UI
    // completion cannot cause a loop back to an already attempted source.
    FVisited:=FVisited+[EntryIdentity(Candidate)];Inc(FSwitches);
    Selected:=Candidate;Result:=True;Exit;
  end;
  ReasonCode:='failover-no-verified-allowed-alternative';
end;

end.
