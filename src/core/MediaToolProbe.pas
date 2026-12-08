unit MediaToolProbe;

interface

uses System.SysUtils, MediaToolRuntime;

const
  MediaProbeEntries = 'format=duration,start_time,format_name,size,bit_rate:'+ 
    'stream=index,codec_type,codec_name,profile,width,height,sample_aspect_ratio,pix_fmt,bits_per_raw_sample,bits_per_sample,'+
    'sample_rate,channels,channel_layout,avg_frame_rate,r_frame_rate,time_base,start_pts,duration_ts,nb_frames,'+
    'start_time,duration,color_range,color_space,color_primaries,color_transfer,extradata_hash:'+ 
    'stream_tags=rotate:stream_disposition=attached_pic:stream_side_data';
  MediaFrameEntries = 'frame=best_effort_timestamp,pts,best_effort_timestamp_time,pts_time,pkt_duration_time,duration_time,key_frame,pict_type';

type
  TMediaToolStream = record
    Index, Width, Height, BitsPerRawSample, SampleRate, Channels, Rotation: Integer;
    CodecType, CodecName, Profile, PixelFormat, ChannelLayout: string;
    AverageFrameRate, FrameRate, TimeBase, ColorRange, ColorSpace, ColorPrimaries, ColorTransfer: string;
    SampleAspectRatio: string;
    SideDataJSON,ExtradataHash: string;
    StartPTS, DurationTS, FrameCount, SkipSamples, DiscardPadding: Int64;
    StartMS, DurationMS: Int64;
    HasStartPTS, HasDurationTS, HasFrameCount, HasSkipSamples, HasDiscardPadding: Boolean;
    HasMasteringMetadata, HasContentLightMetadata, HasDolbyVision, HasHDR10Plus, AttachedPicture: Boolean;
    function IsHDR: Boolean;
  end;
  TMediaToolProbeInfo = record
    DurationMS, StartMS, Bytes, BitRate: Int64;
    FormatName: string;
    Streams: TArray<TMediaToolStream>;
    function FirstVideo(out Stream: TMediaToolStream): Boolean;
    function FirstPlayableVideo(out Stream: TMediaToolStream): Boolean;
    function FirstAudio(out Stream: TMediaToolStream): Boolean;
  end;
  TMediaToolFrame = record
    BestEffortTimestamp, PTS: Int64; // exact ticks in the stream TimeBase; never normalized
    HasTimestamp, HasPTS: Boolean;
    TimestampUS, DurationUS: Int64;
    KeyFrame: Boolean;
    PictureType: string;
  end;

function MediaToolRational(const Value: string): Double;
function ParseMediaToolProbe(const JSON: string; out Info: TMediaToolProbeInfo): Boolean;
function ParseMediaToolFrames(const JSON: string; MaximumFrames: Integer;
  out Frames: TArray<TMediaToolFrame>): Boolean;
function ProbeMediaTool(const Runtime: TMediaToolRuntime; const Source: string;
  const Cancel: TFunc<Boolean>; out Info: TMediaToolProbeInfo; out ErrorText: string; StagedHLS:Boolean=False): Boolean;
function ProbeMediaToolFrames(const Runtime: TMediaToolRuntime; const Source: string;
  StartMS, DurationMS: Int64; MaximumFrames: Integer; const Cancel: TFunc<Boolean>;
  out Frames: TArray<TMediaToolFrame>; out ErrorText: string): Boolean;
function MediaToolHasFilter(const Runtime: TMediaToolRuntime; const Filter: string;
  const Cancel: TFunc<Boolean>): Boolean;

implementation

uses System.JSON, System.Classes, System.Math, System.StrUtils, MediaToolProcess;

function TextField(Obj:TJSONObject;const Name:string;Limit:Integer=512):string;
begin
  Result:='';var Value:=Obj.GetValue(Name);
  if (Value=nil) or (Value is TJSONNull) or (Value is TJSONObject) or (Value is TJSONArray) then Exit;
  Result:=Value.Value;if Length(Result)>Limit then Result:=Copy(Result,1,Limit);
end;

function IntegerField(Obj:TJSONObject;const Name:string;Default:Int64=0):Int64;
begin if not TryStrToInt64(TextField(Obj,Name,64),Result) then Result:=Default;end;

function SmallIntegerField(Obj:TJSONObject;const Name:string;Minimum,Maximum:Integer;Default:Integer=0):Integer;
var Value:Int64;
begin
  Value:=IntegerField(Obj,Name,Default);
  if (Value<Minimum) or (Value>Maximum) then raise EConvertError.Create('Probe field outside limit');
  Result:=Integer(Value);
end;

function SecondsUS(const Value:string;out Microseconds:Int64):Boolean;
var Number:Double;
begin
  Microseconds:=0;Result:=TryStrToFloat(Value,Number,TFormatSettings.Invariant) and
    not IsNan(Number) and not IsInfinite(Number) and (Abs(Number)<=365*86400);
  if Result then Microseconds:=Round(Number*1000000.0);
end;

function MediaToolRational(const Value:string):Double;
begin
  Result:=0;var At:=Pos('/',Value);var A,B:Double;
  if At=0 then begin if not TryStrToFloat(Value,Result,TFormatSettings.Invariant) then Result:=0;end
  else if TryStrToFloat(Copy(Value,1,At-1),A,TFormatSettings.Invariant) and
    TryStrToFloat(Copy(Value,At+1,MaxInt),B,TFormatSettings.Invariant) and (B<>0) then Result:=A/B;
  if IsNan(Result) or IsInfinite(Result) or (Abs(Result)>1000000) then Result:=0;
end;

function TMediaToolStream.IsHDR:Boolean;
begin Result:=SameText(ColorTransfer,'smpte2084') or SameText(ColorTransfer,'arib-std-b67') or
  HasMasteringMetadata or HasDolbyVision or HasHDR10Plus;end;
function TMediaToolProbeInfo.FirstVideo(out Stream:TMediaToolStream):Boolean;
begin
  Stream:=Default(TMediaToolStream);Result:=False;
  for var Item in Streams do if Item.CodecType='video' then begin Stream:=Item;Exit(True);end;
end;
function TMediaToolProbeInfo.FirstPlayableVideo(out Stream:TMediaToolStream):Boolean;
begin
  Stream:=Default(TMediaToolStream);Result:=False;
  for var Item in Streams do if (Item.CodecType='video') and not Item.AttachedPicture then
    begin Stream:=Item;Exit(True);end;
end;
function TMediaToolProbeInfo.FirstAudio(out Stream:TMediaToolStream):Boolean;
begin
  Stream:=Default(TMediaToolStream);Result:=False;
  for var Item in Streams do if Item.CodecType='audio' then begin Stream:=Item;Exit(True);end;
end;

function ParseMediaToolProbe(const JSON:string;out Info:TMediaToolProbeInfo):Boolean;
var Root:TJSONValue;Value:TJSONValue;TimeUS:Int64;
begin
  Result:=False;Info:=Default(TMediaToolProbeInfo);Root:=nil;
  if (Length(JSON)<2) or (Length(JSON)>4*1024*1024) then Exit;
  try
    try
      Root:=TJSONObject.ParseJSONValue(JSON);if not (Root is TJSONObject) then Exit;
      Value:=TJSONObject(Root).GetValue('format');
      if Value is TJSONObject then
      begin
        var Obj:=TJSONObject(Value);Info.FormatName:=TextField(Obj,'format_name');
        if SecondsUS(TextField(Obj,'duration'),TimeUS) and (TimeUS>=0) then Info.DurationMS:=TimeUS div 1000;
        if SecondsUS(TextField(Obj,'start_time'),TimeUS) then Info.StartMS:=TimeUS div 1000;
        Info.Bytes:=Max(Int64(0),IntegerField(Obj,'size'));Info.BitRate:=Max(Int64(0),IntegerField(Obj,'bit_rate'));
      end;
      Value:=TJSONObject(Root).GetValue('streams');if not (Value is TJSONArray) then Exit;
      var Rows:=TJSONArray(Value);if (Rows.Count<1) or (Rows.Count>64) then Exit;
      for var Row in Rows do
      begin
        if not (Row is TJSONObject) then Exit;
        var Obj:=TJSONObject(Row);var Item:=Default(TMediaToolStream);
        Item.Index:=SmallIntegerField(Obj,'index',0,65535,-1);
        Item.CodecType:=TextField(Obj,'codec_type',32);Item.CodecName:=TextField(Obj,'codec_name',64);
        Item.Profile:=TextField(Obj,'profile');Item.PixelFormat:=TextField(Obj,'pix_fmt',64);
        Item.ExtradataHash:=TextField(Obj,'extradata_hash',128);
        if Item.ExtradataHash<>'' then
        begin
          if (Length(Item.ExtradataHash)<>71) or not StartsText('SHA256:',Item.ExtradataHash) then Exit;
          for var HashChar in Copy(Item.ExtradataHash,8,64) do
            if not CharInSet(HashChar,['0'..'9','a'..'f','A'..'F']) then Exit;
          Item.ExtradataHash:=LowerCase(Item.ExtradataHash);
        end;
        Item.Width:=SmallIntegerField(Obj,'width',0,32768);Item.Height:=SmallIntegerField(Obj,'height',0,32768);
        Item.SampleAspectRatio:=TextField(Obj,'sample_aspect_ratio',64);
        if (Item.Width<0) or (Item.Height<0) or (Item.Width>32768) or (Item.Height>32768) then Exit;
        Item.BitsPerRawSample:=SmallIntegerField(Obj,'bits_per_raw_sample',0,64,SmallIntegerField(Obj,'bits_per_sample',0,64));
        Item.SampleRate:=SmallIntegerField(Obj,'sample_rate',0,768000);Item.Channels:=SmallIntegerField(Obj,'channels',0,64);
        if (Item.SampleRate<0) or (Item.SampleRate>768000) or (Item.Channels<0) or (Item.Channels>64) then Exit;
        Item.ChannelLayout:=TextField(Obj,'channel_layout');Item.AverageFrameRate:=TextField(Obj,'avg_frame_rate',64);
        Item.FrameRate:=TextField(Obj,'r_frame_rate',64);Item.TimeBase:=TextField(Obj,'time_base',64);
        Item.ColorRange:=TextField(Obj,'color_range',64);Item.ColorSpace:=TextField(Obj,'color_space',64);
        Item.ColorPrimaries:=TextField(Obj,'color_primaries',64);Item.ColorTransfer:=TextField(Obj,'color_transfer',64);
        Item.HasStartPTS:=TryStrToInt64(TextField(Obj,'start_pts',64),Item.StartPTS);
        Item.HasDurationTS:=TryStrToInt64(TextField(Obj,'duration_ts',64),Item.DurationTS);
        Item.HasFrameCount:=TryStrToInt64(TextField(Obj,'nb_frames',64),Item.FrameCount);
        if SecondsUS(TextField(Obj,'start_time'),TimeUS) then Item.StartMS:=TimeUS div 1000;
        if SecondsUS(TextField(Obj,'duration'),TimeUS) and (TimeUS>=0) then Item.DurationMS:=TimeUS div 1000;
        var Disposition:=Obj.GetValue('disposition');
        if Disposition is TJSONObject then Item.AttachedPicture:=IntegerField(TJSONObject(Disposition),'attached_pic')<>0;
        var Tags:=Obj.GetValue('tags');if Tags is TJSONObject then Item.Rotation:=SmallIntegerField(TJSONObject(Tags),'rotate',-36000,36000);
        var Side:=Obj.GetValue('side_data_list');
        if Side is TJSONArray then
        begin
          if TJSONArray(Side).Count>64 then Exit;
          Item.SideDataJSON:=Side.ToJSON;if Length(Item.SideDataJSON)>65536 then Exit;
          for var Entry in TJSONArray(Side) do if Entry is TJSONObject then
          begin
            var Data:=TJSONObject(Entry);var Kind:=LowerCase(TextField(Data,'side_data_type'));
            Item.HasMasteringMetadata:=Item.HasMasteringMetadata or Kind.Contains('mastering display');
            Item.HasContentLightMetadata:=Item.HasContentLightMetadata or Kind.Contains('content light');
            Item.HasDolbyVision:=Item.HasDolbyVision or Kind.Contains('dovi') or Kind.Contains('dolby vision');
            Item.HasHDR10Plus:=Item.HasHDR10Plus or Kind.Contains('smpte2094') or Kind.Contains('hdr10+');
            if Kind.Contains('display matrix') then Item.Rotation:=SmallIntegerField(Data,'rotation',-36000,36000,Item.Rotation);
            if TryStrToInt64(TextField(Data,'skip_samples',64),Item.SkipSamples) then Item.HasSkipSamples:=True;
            if TryStrToInt64(TextField(Data,'discard_padding',64),Item.DiscardPadding) then Item.HasDiscardPadding:=True;
          end;
        end;
        Info.Streams:=Info.Streams+[Item];
      end;
      Result:=Length(Info.Streams)>0;
    except Result:=False;Info:=Default(TMediaToolProbeInfo);end;
  finally Root.Free;if not Result then Info:=Default(TMediaToolProbeInfo);end;
end;

function ParseMediaToolFrames(const JSON:string;MaximumFrames:Integer;out Frames:TArray<TMediaToolFrame>):Boolean;
var Root:TJSONValue;
begin
  Result:=False;Frames:=nil;Root:=nil;
  if (MaximumFrames<1) or (MaximumFrames>20000) or (Length(JSON)>8*1024*1024) then Exit;
  try
    try
      Root:=TJSONObject.ParseJSONValue(JSON);if not (Root is TJSONObject) then Exit;
      var Value:=TJSONObject(Root).GetValue('frames');if not (Value is TJSONArray) then Exit;
      if TJSONArray(Value).Count>MaximumFrames then Exit;
      SetLength(Frames,TJSONArray(Value).Count);var FrameIndex:=0;
      for var Row in TJSONArray(Value) do
      begin
        if not (Row is TJSONObject) then Exit;
        var Obj:=TJSONObject(Row);var Item:=Default(TMediaToolFrame);
        Item.HasTimestamp:=TryStrToInt64(TextField(Obj,'best_effort_timestamp',64),Item.BestEffortTimestamp);
        Item.HasPTS:=TryStrToInt64(TextField(Obj,'pts',64),Item.PTS);
        if not SecondsUS(TextField(Obj,'best_effort_timestamp_time'),Item.TimestampUS) and
          not SecondsUS(TextField(Obj,'pts_time'),Item.TimestampUS) and
          not Item.HasTimestamp and not Item.HasPTS then Exit;
        if not SecondsUS(TextField(Obj,'duration_time'),Item.DurationUS) then
          SecondsUS(TextField(Obj,'pkt_duration_time'),Item.DurationUS);
        if Item.DurationUS<0 then Exit;
        Item.KeyFrame:=IntegerField(Obj,'key_frame')<>0;Item.PictureType:=TextField(Obj,'pict_type',8);
        Frames[FrameIndex]:=Item;Inc(FrameIndex);
      end;
      Result:=Length(Frames)>0;
    except Result:=False;Frames:=nil;end;
  finally Root.Free;if not Result then Frames:=nil;end;
end;

function ProbeMediaTool(const Runtime:TMediaToolRuntime;const Source:string;const Cancel:TFunc<Boolean>;
  out Info:TMediaToolProbeInfo;out ErrorText:string;StagedHLS:Boolean):Boolean;
begin
  Result:=False;Info:=Default(TMediaToolProbeInfo);ErrorText:='media_probe_failed';
  if (Source='') or Source.Contains(#0) or Source.Contains('://') then Exit;
  var Options:=DefaultMediaToolRunOptions(45000);Options.CaptureOutput:=True;
  var Run:TMediaToolRunResult;
  var Arguments:TArray<string>:=TArray<string>.Create('-v','error','-protocol_whitelist','file,pipe');
  if StagedHLS then
  begin
    // Only caller-owned IPTVHLSStage manifests may enable opaque .bin segments.
    // Sources/keys/headers have already been removed by the staging layer.
    if not SameText(ExtractFileExt(Source),'.m3u8') then Exit;
    Arguments:=Arguments+['-allowed_extensions','bin,m3u8','-extension_picky','0'];
  end;
  Arguments:=Arguments+['-show_data_hash','sha256','-show_entries',MediaProbeEntries,'-of','json','-i',Source];
  if not RunMediaToolProcess(Runtime.FFprobePath,Arguments,'',Options,Cancel,nil,Run) then
  begin ErrorText:=Run.ErrorCode;Exit;end;
  Result:=ParseMediaToolProbe(Run.Output,Info);if Result then ErrorText:='';
end;

function ProbeMediaToolFrames(const Runtime:TMediaToolRuntime;const Source:string;StartMS,DurationMS:Int64;
  MaximumFrames:Integer;const Cancel:TFunc<Boolean>;out Frames:TArray<TMediaToolFrame>;out ErrorText:string):Boolean;
begin
  Result:=False;Frames:=nil;ErrorText:='frame_probe_failed';
  if (Source='') or Source.Contains(#0) or Source.Contains('://') or
    (StartMS<0) or (DurationMS<=0) or (DurationMS>600000) or (MaximumFrames<1) or (MaximumFrames>20000) then Exit;
  var Interval:=FormatFloat('0.000',StartMS/1000.0,TFormatSettings.Invariant)+'%+'+
    FormatFloat('0.000',DurationMS/1000.0,TFormatSettings.Invariant);
  var Options:=DefaultMediaToolRunOptions(120000);Options.CaptureOutput:=True;Options.MaximumOutputBytes:=8*1024*1024;
  var Run:TMediaToolRunResult;
  if not RunMediaToolProcess(Runtime.FFprobePath,['-v','error','-protocol_whitelist','file,pipe',
    '-select_streams','v:0','-read_intervals',Interval,'-show_frames','-show_entries',MediaFrameEntries,
    '-of','json','-i',Source],'',Options,Cancel,nil,Run) then begin ErrorText:=Run.ErrorCode;Exit;end;
  Result:=ParseMediaToolFrames(Run.Output,MaximumFrames,Frames);if Result then ErrorText:='';
end;

function MediaToolHasFilter(const Runtime:TMediaToolRuntime;const Filter:string;const Cancel:TFunc<Boolean>):Boolean;
begin
  Result:=False;if (Filter='') or (Length(Filter)>80) then Exit;
  for var C in Filter do if not CharInSet(C,['a'..'z','A'..'Z','0'..'9','_']) then Exit;
  var Options:=DefaultMediaToolRunOptions(15000);Options.CaptureOutput:=True;Options.MaximumOutputBytes:=1024*1024;
  var Run:TMediaToolRunResult;
  if not RunMediaToolProcess(Runtime.FFmpegPath,['-hide_banner','-filters'],'',Options,Cancel,nil,Run) then Exit;
  var Lines:=TStringList.Create;
  try
    Lines.Text:=Run.Output;
    for var Line in Lines do if Pos(' '+Filter+' ',Line)>0 then Exit(True);
  finally Lines.Free;end;
end;

end.
