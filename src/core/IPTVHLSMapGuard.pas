unit IPTVHLSMapGuard;

interface

uses System.SysUtils, System.Generics.Collections;

type
  EIPTVHLSMapValidation=class(Exception);
  // One worker owns this validator. Initial maps are retained by the stage
  // until all consumers have joined. Identical map bytes need no child process.
  TIPTVHLSMapGuard=class
  private
    FFirstPaths,FFirstHashes,FSignatures:TDictionary<string,string>;
    function Signature(const Path,Digest:string;const Cancel:TFunc<Boolean>):string;
  public
    constructor Create;
    destructor Destroy;override;
    procedure Verify(const Track,Path,Digest:string;const Cancel:TFunc<Boolean>);
    function KeepsFile(const Path:string):Boolean;
  end;

implementation

uses System.Hash, System.StrUtils, MediaToolRuntime, MediaToolProbe;

constructor TIPTVHLSMapGuard.Create;
begin
  inherited Create;FFirstPaths:=TDictionary<string,string>.Create;
  FFirstHashes:=TDictionary<string,string>.Create;FSignatures:=TDictionary<string,string>.Create;
end;

destructor TIPTVHLSMapGuard.Destroy;
begin FSignatures.Free;FFirstHashes.Free;FFirstPaths.Free;inherited;end;

function TIPTVHLSMapGuard.Signature(const Path,Digest:string;const Cancel:TFunc<Boolean>):string;
begin
  if FSignatures.TryGetValue(Digest,Result) then Exit;
  if FSignatures.Count>=64 then raise EIPTVHLSMapValidation.Create('hls-map-configuration-limit');
  var Runtime:TMediaToolRuntime;var Info:TMediaToolProbeInfo;var Why:string;
  if not ResolveMediaToolRuntime(Runtime,Why) or not ProbeMediaTool(Runtime,Path,Cancel,Info,Why) then
    raise EIPTVHLSMapValidation.Create('hls-map-validation-unavailable');
  var Value:='';var Count:=0;
  for var Stream in Info.Streams do
  begin
    if (Stream.CodecType<>'video') and (Stream.CodecType<>'audio') then Continue;
    Inc(Count);
    // A differing ISO BMFF initialization file may change track IDs/timescale
    // without changing codec configuration. Exact codec extradata makes that
    // distinction without decoding/transcoding media frames.
    if (Stream.CodecName='') or (Stream.ExtradataHash='') then
      raise EIPTVHLSMapValidation.Create('hls-map-codec-configuration-unavailable');
    Value:=Value+Stream.CodecType+#0+Stream.CodecName+#0+Stream.ExtradataHash+#0+
      IntToStr(Stream.Width)+':'+IntToStr(Stream.Height)+':'+IntToStr(Stream.SampleRate)+':'+
      IntToStr(Stream.Channels)+':'+Stream.ChannelLayout+#10;
  end;
  if (Count=0) or (Count>16) then raise EIPTVHLSMapValidation.Create('hls-map-stream-layout-invalid');
  Result:=LowerCase(THashSHA2.GetHashString(Value));FSignatures.Add(Digest,Result);
end;

procedure TIPTVHLSMapGuard.Verify(const Track,Path,Digest:string;const Cancel:TFunc<Boolean>);
begin
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('hls-paused');
  var FirstHash:string;
  if not FFirstHashes.TryGetValue(Track,FirstHash) then
  begin
    if FFirstHashes.Count>=12 then raise EIPTVHLSMapValidation.Create('hls-map-track-limit');
    FFirstHashes.Add(Track,Digest);FFirstPaths.Add(Track,Path);Exit;
  end;
  if FirstHash=Digest then Exit;
  if Signature(FFirstPaths[Track],FirstHash,Cancel)<>Signature(Path,Digest,Cancel) then
    raise EIPTVHLSMapValidation.Create('hls-changing-codec-configuration-not-supported');
end;

function TIPTVHLSMapGuard.KeepsFile(const Path:string):Boolean;
begin
  Result:=False;
  for var Value in FFirstPaths.Values do if SameText(Value,Path) then Exit(True);
end;

end.
