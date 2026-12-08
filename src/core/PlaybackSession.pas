unit PlaybackSession;

interface

uses System.SysUtils;

type
  TMediaSourceKind = (msLocal, msNetwork, msPlatform, msIPTV, msCapture, msTimeshift);
  TPlaybackPhase = (ppIdle, ppResolving, ppOpening, ppBuffering, ppPlaying,
    ppPaused, ppRecovering, ppStopping, ppEnded, ppFailed);
  TMediaDescriptor = record
    Kind: TMediaSourceKind;
    ContentID, SourceID, OriginalLocation, Location, AudioLocation, Title: string;
    UserAgent, Referrer, AudioUserAgent, AudioReferrer: string;
    IsLive, Seekable, HasVideo: Boolean;
    Height: Integer;
    FPS: Double;
    ResumeMS: Int64;
    function Valid(out Reason: string): Boolean;
  end;
  TPlaybackTicket = UInt64;
  // Owned exclusively by the UI thread. Workers receive a ticket + value DTO,
  // and may publish only on the UI thread after the independent lifetime guard.
  TPlaybackSession = class
  private
    FTicket: TPlaybackTicket;
    FPhase: TPlaybackPhase;
    FMedia: TMediaDescriptor;
    FConfirmed, FHistoryClaimed: Boolean;
    FRenewals: Integer;
    FReason: string;
  public
    function BeginRequest(const Media: TMediaDescriptor; Resolving: Boolean): TPlaybackTicket;
    function IsCurrent(Ticket: TPlaybackTicket): Boolean;
    function Resolve(Ticket: TPlaybackTicket; const Media: TMediaDescriptor): Boolean;
    function Observe(Ticket: TPlaybackTicket; Phase: TPlaybackPhase): Boolean;
    function Fail(Ticket: TPlaybackTicket; const Reason: string): Boolean;
    function TryRenew(Ticket: TPlaybackTicket): Boolean;
    function ClaimConfirmedHistory(Ticket: TPlaybackTicket): Boolean;
    procedure Stop;
    property Ticket: TPlaybackTicket read FTicket;
    property Phase: TPlaybackPhase read FPhase;
    property Media: TMediaDescriptor read FMedia;
    property Confirmed: Boolean read FConfirmed;
    property Reason: string read FReason;
  end;

procedure NewMediaLifetime(out IsAlive: TFunc<Boolean>; out Close: TProc);
function SafeMediaHeader(const Value: string): Boolean;

implementation

uses System.Classes, System.SyncObjs, System.Math;

function SafeMediaHeader(const Value: string): Boolean;
begin
  Result := Length(Value) <= 2048;
  if not Result then Exit;
  for var C in Value do if (C < ' ') or (C = #127) then Exit(False);
end;

function TMediaDescriptor.Valid(out Reason: string): Boolean;
begin
  Reason := '';
  if (Length(Location) > 16384) or (Length(AudioLocation) > 16384) or
    (Length(OriginalLocation) > 16384) then Reason := 'media_address_limit'
  else if (Length(ContentID) > 512) or (Length(SourceID) > 512) then Reason := 'media_identity_limit'
  else if not SafeMediaHeader(UserAgent) or not SafeMediaHeader(Referrer) or
    not SafeMediaHeader(AudioUserAgent) or not SafeMediaHeader(AudioReferrer) then Reason := 'invalid_media_header'
  else if (Height < 0) or (Height > 16384) or IsNan(FPS) or IsInfinite(FPS) or
    (FPS < 0) or (FPS > 1000) or (ResumeMS < 0) then Reason := 'invalid_media_metadata';
  for var C in Location do if (C = #0) or (C = #10) or (C = #13) then Reason := 'invalid_media_address';
  for var C in AudioLocation do if (C = #0) or (C = #10) or (C = #13) then Reason := 'invalid_audio_address';
  Result := Reason = '';
end;

procedure NewMediaLifetime(out IsAlive: TFunc<Boolean>; out Close: TProc);
var Dead: Integer;
begin
  Dead := 0;
  IsAlive := function: Boolean begin Result := TInterlocked.CompareExchange(Dead,0,0)=0; end;
  Close := procedure begin TInterlocked.Exchange(Dead,1); end;
end;

function TPlaybackSession.BeginRequest(const Media: TMediaDescriptor; Resolving: Boolean): TPlaybackTicket;
var Why: string;
begin
  if not Media.Valid(Why) then raise EArgumentException.Create(Why);
  Inc(FTicket);
  if FTicket=0 then Inc(FTicket);
  FMedia := Media;
  FConfirmed := False; FHistoryClaimed := False; FRenewals := 0; FReason := '';
  if Resolving then FPhase := ppResolving else FPhase := ppOpening;
  Result := FTicket;
end;

function TPlaybackSession.IsCurrent(Ticket: TPlaybackTicket): Boolean;
begin
  Result := (Ticket<>0) and (Ticket=FTicket) and not (FPhase in [ppIdle,ppStopping]);
end;

function TPlaybackSession.Resolve(Ticket: TPlaybackTicket; const Media: TMediaDescriptor): Boolean;
var Why: string;
begin
  Result := IsCurrent(Ticket) and (FPhase in [ppResolving,ppRecovering]) and Media.Valid(Why);
  if not Result then Exit;
  // A refreshed CDN URL cannot replace the identity which owns this session.
  if (FMedia.ContentID<>'') and (Media.ContentID<>FMedia.ContentID) then Exit(False);
  FMedia := Media; FPhase := ppOpening;
end;

function TPlaybackSession.Observe(Ticket: TPlaybackTicket; Phase: TPlaybackPhase): Boolean;
begin
  Result := IsCurrent(Ticket) and not (FPhase in [ppResolving,ppRecovering,ppFailed,ppEnded]);
  if not Result then Exit;
  if not (Phase in [ppOpening,ppBuffering,ppPlaying,ppPaused,ppEnded,ppFailed]) then Exit(False);
  // A late Opening event cannot move a confirmed session back to startup.
  if FConfirmed and (Phase=ppOpening) then Exit(False);
  FPhase := Phase;
  if Phase in [ppPlaying,ppPaused] then FConfirmed := True;
end;

function TPlaybackSession.Fail(Ticket: TPlaybackTicket; const Reason: string): Boolean;
begin
  Result := IsCurrent(Ticket);
  if Result then begin FPhase := ppFailed; FReason := Copy(Reason,1,128); end;
end;

function TPlaybackSession.TryRenew(Ticket: TPlaybackTicket): Boolean;
begin
  Result := IsCurrent(Ticket) and (FMedia.Kind=msPlatform) and
    (FRenewals=0) and (FPhase in [ppOpening,ppBuffering,ppPlaying,ppPaused,ppFailed,ppEnded]);
  // ppEnded: an expired signed URL ends the stream early (the caller checks
  // that the end came well before the known duration).
  if Result then begin Inc(FRenewals); FPhase:=ppRecovering; end;
end;

function TPlaybackSession.ClaimConfirmedHistory(Ticket: TPlaybackTicket): Boolean;
begin
  Result := IsCurrent(Ticket) and FConfirmed and not FHistoryClaimed;
  if Result then FHistoryClaimed := True;
end;

procedure TPlaybackSession.Stop;
begin
  FPhase := ppStopping;
  Inc(FTicket); if FTicket=0 then Inc(FTicket);
  FMedia := Default(TMediaDescriptor);
  FConfirmed:=False; FHistoryClaimed:=False; FReason:=''; FRenewals:=0;
  FPhase := ppIdle;
end;

end.
