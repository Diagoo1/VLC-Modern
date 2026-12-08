unit ProgrammeGuide;

interface

uses System.SysUtils, System.Classes, System.Generics.Collections, System.JSON;

type
  TProgramme = record
    StartUTC, EndUTC: TDateTime;
    Title, Description: string;
    Category, EpisodeID, EpisodeSystem: string;
  end;

  TEPGCurrentInfo = record
    HasProgram: Boolean;
    CurrentTitle, CurrentDescription: string;
    CurrentStartLocal, CurrentEndLocal: TDateTime;
    ProgressPercent: Integer;
    NextTitle: string;
    NextStartLocal, NextEndLocal: TDateTime;
  end;

  TProgrammeGuide = class
  private
    FChannels: TObjectDictionary<string, TList<TProgramme>>;
    FChannelOrder:TList<string>;
    FProgrammeCount:Integer;
    FMemoryBytes:Int64;
    procedure RecountCache;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure LoadXML(const Content: string);
    procedure LoadStream(Input:TStream);
    procedure LoadFile(const FileName:string);
    procedure ReplaceChannel(const ChannelID: string; const Items: TArray<TProgramme>);
    function ChannelProgrammes(const ChannelID: string): TArray<TProgramme>;
    function Describe(const ChannelID: string; NowUTC: TDateTime): string;
    function GetCurrentProgram(const ChannelID: string; NowUTC: TDateTime): TEPGCurrentInfo;
  end;

function TryParseXMLTVTime(const Text:string; out Value:TDateTime):Boolean;
function ReadXMLTVStream(Input:TStream; const Publish:TProc<string,TProgramme>;
  const Cancel:TFunc<Boolean> = nil):Integer;
function ReadXMLTVFile(const FileName:string; const Publish:TProc<string,TProgramme>;
  const Cancel:TFunc<Boolean> = nil):Integer;
function ParseProviderProgrammes(Root: TJSONValue; EncodedText: Boolean): TArray<TProgramme>;
function TryParseProviderProgrammes(Root: TJSONValue; EncodedText: Boolean;
  out Items: TArray<TProgramme>; const ChannelID: string = ''): Boolean;
function MergeProgrammeSchedules(const Preferred, Supplemental: TArray<TProgramme>): TArray<TProgramme>;

implementation

uses Winapi.Windows, Winapi.ActiveX, System.Win.ComObj, System.ZLib, System.DateUtils, System.Math,
  System.Generics.Defaults, System.NetEncoding, System.RegularExpressions, IPTVProviders, IPTVXMLAllocator, IPTVXZ;

function TryParseXMLTVTime(const Text:string; out Value:TDateTime):Boolean;
var S,Digits,Zone:string; Year,Month,Day,Hour,Minute,Second,Offset,H,M:Integer;
  function Component(Start,Count,DefaultValue:Integer):Integer;
  begin
    if Length(Digits)>=Start+Count-1 then Result:=StrToInt(Copy(Digits,Start,Count))
    else Result:=DefaultValue;
  end;
begin
  Result:=False;Value:=0;S:=Trim(Text);
  if not TRegEx.IsMatch(S,'\A[0-9]{4}(?:[0-9]{2}){0,5}(?:\s*(?:[+-][0-9]{4}|Z|UTC|GMT|BST|CET|CEST))?\z',[roIgnoreCase]) then Exit;
  Digits:=TRegEx.Match(S,'^[0-9]+').Value;
  Zone:=UpperCase(Trim(Copy(S,Length(Digits)+1,MaxInt)));
  try
    Year:=Component(1,4,1);Month:=Component(5,2,1);Day:=Component(7,2,1);
    Hour:=Component(9,2,0);Minute:=Component(11,2,0);Second:=Component(13,2,0);
    Value:=EncodeDate(Year,Month,Day)+EncodeTime(Hour,Minute,Second,0);
    Offset:=0;
    if (Zone='BST') or (Zone='CET') then Offset:=60
    else if Zone='CEST' then Offset:=120
    else if (Length(Zone)=5) and CharInSet(Zone[1],['+','-']) then
    begin
      H:=StrToInt(Copy(Zone,2,2));M:=StrToInt(Copy(Zone,4,2));
      if (H>23) or (M>59) then begin Value:=0;Exit;end;
      Offset:=H*60+M;if Zone[1]='-' then Offset:=-Offset;
    end;
    Value:=IncMinute(Value,-Offset);
    if (Value<EncodeDate(1,1,1)) or (Value>=EncodeDate(9999,12,31)+1) then begin Value:=0;Exit;end;
    Result:=True;
  except Value:=0;Result:=False;end;
end;

function XMLTVTime(const Text:string; out Value:TDateTime):Boolean;
begin Result:=TryParseXMLTVTime(Text,Value);end;

type
  // ABI follows Microsoft's Windows SDK xmllite.h. XmlLite is part of Windows;
  // no DOM, COM XML document, or separately shipped parser is instantiated.
  IGuideXmlReader = interface(IUnknown)
    ['{7279FC81-709D-4095-B63D-69FE4B0D9030}']
    function SetInput(Input:IUnknown):HRESULT; stdcall;
    function GetProperty(PropertyID:UINT; out Value:NativeInt):HRESULT; stdcall;
    function SetProperty(PropertyID:UINT; Value:NativeInt):HRESULT; stdcall;
    function Read(out NodeType:Integer):HRESULT; stdcall;
    function GetNodeType(out NodeType:Integer):HRESULT; stdcall;
    function MoveToFirstAttribute:HRESULT; stdcall;
    function MoveToNextAttribute:HRESULT; stdcall;
    function MoveToAttributeByName(LocalName,NamespaceURI:PWideChar):HRESULT; stdcall;
    function MoveToElement:HRESULT; stdcall;
    function GetQualifiedName(out Value:PWideChar; out Count:UINT):HRESULT; stdcall;
    function GetNamespaceUri(out Value:PWideChar; out Count:UINT):HRESULT; stdcall;
    function GetLocalName(out Value:PWideChar; out Count:UINT):HRESULT; stdcall;
    function GetPrefix(out Value:PWideChar; out Count:UINT):HRESULT; stdcall;
    function GetValue(out Value:PWideChar; out Count:UINT):HRESULT; stdcall;
    function ReadValueChunk(Buffer:PWideChar; Count:UINT; out ReadCount:UINT):HRESULT; stdcall;
    function GetBaseUri(out Value:PWideChar; out Count:UINT):HRESULT; stdcall;
    function IsDefault:BOOL; stdcall;
    function IsEmptyElement:BOOL; stdcall;
    function GetLineNumber(out Number:UINT):HRESULT; stdcall;
    function GetLinePosition(out Position:UINT):HRESULT; stdcall;
    function GetAttributeCount(out Count:UINT):HRESULT; stdcall;
    function GetDepth(out Depth:UINT):HRESULT; stdcall;
    function IsEOF:BOOL; stdcall;
  end;
  IGuideSequentialStream = interface(IUnknown)
    ['{0C733A30-2A1C-11CE-ADE5-00AA0044773D}']
    function Read(Buffer:Pointer; Count:LongWord; ReadCount:PLongWord):HRESULT; stdcall;
    function Write(Buffer:Pointer; Count:LongWord; Written:PLongWord):HRESULT; stdcall;
  end;
  TGuideInput = class(TInterfacedObject,IGuideSequentialStream)
  private
    FStream:TStream;
    FCancel:TFunc<Boolean>;
    FRead:Int64;
    FPrefix:TBytes;
    FPrefixAt:Integer;
  public
    constructor Create(Stream:TStream; const Cancel:TFunc<Boolean>);
    function Read(Buffer:Pointer; Count:LongWord; ReadCount:PLongWord):HRESULT; stdcall;
    function Write(Buffer:Pointer; Count:LongWord; Written:PLongWord):HRESULT; stdcall;
  end;
  TCreateGuideReader = function(const IID:TGUID; out Reader:IGuideXmlReader; Allocator:Pointer):HRESULT; stdcall;

procedure IgnoreExternalXMLTVDoctype(var Bytes:TBytes);
var At:Integer;Seen:Boolean;
  function AtToken(const Token:AnsiString):Boolean;
  begin
    Result:=False;if At+Length(Token)>Length(Bytes) then Exit;
    for var I:=1 to Length(Token) do if Bytes[At+I-1]<>Ord(Token[I]) then Exit;
    Result:=True;
  end;
  function EndToken(const Token:AnsiString):Integer;
  begin
    while At<Length(Bytes) do
    begin if AtToken(Token) then Exit(At+Length(Token));Inc(At);end;
    raise EConvertError.Create('XMLTV prolog exceeds the 64 KiB limit or is incomplete.');
  end;
begin
  At:=0;Seen:=False;
  // UTF-16 feeds remain accepted by XmlLite, but their DTDs are still rejected.
  // This byte-preserving prefilter only handles ASCII-compatible XML prologs.
  if (Length(Bytes)>=2) and (((Bytes[0]=$FF) and (Bytes[1]=$FE)) or
    ((Bytes[0]=$FE) and (Bytes[1]=$FF))) then Exit;
  if (Length(Bytes)>=3) and (Bytes[0]=$EF) and (Bytes[1]=$BB) and (Bytes[2]=$BF) then At:=3;
  while At<Length(Bytes) do
  begin
    while (At<Length(Bytes)) and (Bytes[At] in [9,10,13,32]) do Inc(At);
    if AtToken('<?') then begin Inc(At,2);At:=EndToken('?>');Continue;end;
    if AtToken('<!--') then begin Inc(At,4);At:=EndToken('-->');Continue;end;
    if not AtToken('<!DOCTYPE') then Exit;
    if Seen then raise EConvertError.Create('Duplicate XMLTV document type.');Seen:=True;
    var First:=At;Inc(At,9);var Quote:Byte:=0;
    while At<Length(Bytes) do
    begin
      var B:=Bytes[At];
      if (B=Ord('[')) or (B=0) or ((B<32) and not (B in [9,10,13])) or (B>126) then
        raise EConvertError.Create('XMLTV internal DTD subsets are prohibited.');
      if Quote<>0 then begin if B=Quote then Quote:=0;end
      else if B in [34,39] then Quote:=B
      else if B=Ord('>') then Break;
      Inc(At);if At-First>4096 then raise EConvertError.Create('XMLTV document type size limit.');
    end;
    if At>=Length(Bytes) then raise EConvertError.Create('Incomplete XMLTV document type.');
    var Declaration:='';
    for var I:=First to At do Declaration:=Declaration+Char(Bytes[I]);
    // Only an external identifier (or bare tv) is discarded. The native XML
    // reader still prohibits every DTD/entity expansion and has no resolver.
    if not TRegEx.IsMatch(Declaration,
      '\A<!DOCTYPE\s+tv(?:\s+SYSTEM\s+(?:"[^"<>]*"|''[^''<>]*'')|'+
      '\s+PUBLIC\s+(?:"[^"<>]*"|''[^''<>]*'')\s+(?:"[^"<>]*"|''[^''<>]*''))?\s*>\z') then
      raise EConvertError.Create('Unsupported XMLTV document type.');
    for var I:=First to At do if not (Bytes[I] in [10,13]) then Bytes[I]:=32;
    Inc(At);
  end;
end;

constructor TGuideInput.Create(Stream:TStream; const Cancel:TFunc<Boolean>);
begin
  inherited Create;FStream:=Stream;FCancel:=Cancel;SetLength(FPrefix,64*1024);
  var Used:=0;
  while Used<Length(FPrefix) do
  begin
    if Assigned(FCancel) and FCancel() then raise EAbort.Create('Guide import cancelled.');
    var Count:=FStream.Read(FPrefix[Used],Length(FPrefix)-Used);
    if Count=0 then Break;Inc(Used,Count);
  end;
  SetLength(FPrefix,Used);IgnoreExternalXMLTVDoctype(FPrefix);
end;

function TGuideInput.Read(Buffer:Pointer; Count:LongWord; ReadCount:PLongWord):HRESULT;
var N:Integer;
begin
  if ReadCount<>nil then ReadCount^ := 0;
  try
    if Assigned(FCancel) and FCancel() then Exit(E_ABORT);
    if (Count>MaxInt) or (FRead+Count>512*Int64(1024)*1024) then Exit(E_FAIL);
    N:=Min(Integer(Count),Length(FPrefix)-FPrefixAt);
    if N>0 then begin Move(FPrefix[FPrefixAt],Buffer^,N);Inc(FPrefixAt,N);end;
    if N<Integer(Count) then Inc(N,FStream.Read(PByte(NativeUInt(Buffer)+NativeUInt(N))^,Integer(Count)-N));
    Inc(FRead,N);
    if ReadCount<>nil then ReadCount^ := N;
    if LongWord(N)=Count then Result := S_OK else Result := S_FALSE;
  except Result := E_FAIL; end;
end;

function TGuideInput.Write(Buffer:Pointer; Count:LongWord; Written:PLongWord):HRESULT;
begin if Written<>nil then Written^ := 0; Result := E_NOTIMPL; end;

function ReadXMLTVStream(Input:TStream; const Publish:TProc<string,TProgramme>;
  const Cancel:TFunc<Boolean>):Integer;
const ReaderID:TGUID = '{7279FC81-709D-4095-B63D-69FE4B0D9030}';
var Reader:IGuideXmlReader; Adapter:IGuideSequentialStream; Module:HMODULE;
  Budget:IXMLBudgetMalloc;
  CreateReader:TCreateGuideReader; SystemPath:array[0..MAX_PATH] of Char;
  NodeType,SeenProgrammes:Integer; Depth:UINT; HR,Initialized:HRESULT; Name,Channel,Field,Text,PendingEpisodeSystem:string;
  P:PWideChar; Count:UINT; Item:TProgramme; InProgramme,ValidTime,RootSeen,StopMissing:Boolean;
  Pending:TDictionary<string,TProgramme>;PendingBytes:Int64;
  Buffer:array[0..2047] of WideChar; ValueCount:UINT;
  function Attribute(const AttributeName:string):string;
  begin
    Result := '';
    if Reader.MoveToAttributeByName(PWideChar(AttributeName),nil)=S_OK then
    begin
      OleCheck(Reader.GetValue(P,Count));
      if Count>4096 then raise EConvertError.Create('XMLTV attribute size limit exceeded.');
      SetString(Result,P,Count);
      OleCheck(Reader.MoveToElement);
    end;
  end;
  procedure AppendField;
  var Maximum:Integer;
  begin
    if Field='desc' then Maximum := 16384 else Maximum := 4096;
    repeat
      HR := Reader.ReadValueChunk(@Buffer[0],Length(Buffer),ValueCount);
      OleCheck(HR);
      if (ValueCount>0) and (Length(Text)<Maximum) then
      begin
        var Chunk:string; SetString(Chunk,PWideChar(@Buffer[0]),Min(Integer(ValueCount),Maximum-Length(Text)));
        Text := Text+Chunk;
      end;
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('Guide import cancelled.');
    until (HR=S_FALSE) or (ValueCount=0);
  end;
  function PendingSize(const Key:string; const Value:TProgramme):Int64;
  begin Result:=128+2*Int64(Length(Key)+Length(Value.Title)+Length(Value.Description)+
    Length(Value.Category)+Length(Value.EpisodeID)+Length(Value.EpisodeSystem));end;
  procedure EmitProgramme(const Key:string; const Value:TProgramme);
  begin
    Inc(Result);
    if Result>1000000 then raise EConvertError.Create('XMLTV programme count limit exceeded.');
    Publish(Key,Value);
  end;
  procedure CompleteProgramme;
  var Prior:TProgramme;
  begin
    if not ValidTime or (Channel='') or (Item.Title='') then Exit;
    if Pending.TryGetValue(Channel,Prior) then
    begin
      // Infer only from the next valid, later start on the SAME channel. Never
      // invent an end for the last row, or accept a backwards schedule silently.
      if Item.StartUTC<=Prior.StartUTC then
        raise EConvertError.Create('Unordered XMLTV programmes cannot infer a missing stop.');
      Dec(PendingBytes,PendingSize(Channel,Prior));Pending.Remove(Channel);
      if Item.StartUTC-Prior.StartUTC<=7 then
      begin Prior.EndUTC:=Item.StartUTC;EmitProgramme(Channel,Prior);end;
    end;
    if not StopMissing then EmitProgramme(Channel,Item)
    else
    begin
      if (Pending.Count>=4096) or (PendingBytes+PendingSize(Channel,Item)>16*1024*1024) then
        raise EConvertError.Create('XMLTV pending programme memory limit exceeded.');
      Pending.Add(Channel,Item);Inc(PendingBytes,PendingSize(Channel,Item));
    end;
  end;
  procedure EndField;
  begin
    if (Field='title') and (Item.Title='') then Item.Title := Trim(Text)
    else if (Field='desc') and (Item.Description='') then Item.Description := Trim(Text)
    else if (Field='category') and (Item.Category='') then Item.Category := Trim(Text)
    else if (Field='episode-num') and (Item.EpisodeID='') and (Trim(Text)<>'') then
    begin Item.EpisodeID := Trim(Text); Item.EpisodeSystem := PendingEpisodeSystem; end;
    Field := ''; Text := '';
  end;
begin
  Result := 0;
  if (Input=nil) or not Assigned(Publish) then raise EArgumentException.Create('Guide input and consumer are required.');
  Module := 0; Reader := nil; Adapter := nil; Budget := nil;
  Pending:=TDictionary<string,TProgramme>.Create;PendingBytes:=0;
  Initialized := CoInitializeEx(nil,COINIT_MULTITHREADED);
  try
    var SystemLength := GetSystemDirectory(@SystemPath[0],Length(SystemPath));
    if (SystemLength=0) or (SystemLength>=Cardinal(Length(SystemPath))) then
      raise EConvertError.Create('Windows system directory is unavailable.');
    Module := LoadLibrary(PChar(IncludeTrailingPathDelimiter(string(PChar(@SystemPath[0])))+'xmllite.dll'));
    if Module=0 then raise EConvertError.Create('Windows XmlLite is unavailable.');
    @CreateReader := GetProcAddress(Module,'CreateXmlReader');
    if not Assigned(CreateReader) then raise EConvertError.Create('Windows XmlLite is unavailable.');
    // XmlLite allocates names and attribute values internally before GetValue.
    // The bounded IMalloc caps that native parser heap as well as our row buffers.
    Budget := CreateXMLBudgetAllocator(16*1024*1024) as IXMLBudgetMalloc;
    OleCheck(CreateReader(ReaderID,Reader,Pointer(Budget)));
    OleCheck(Reader.SetProperty(1,2)); // document conformance
    OleCheck(Reader.SetProperty(4,0)); // prohibit all DTD processing
    OleCheck(Reader.SetProperty(3,0)); // no external resolver/network/entity access
    OleCheck(Reader.SetProperty(6,64)); // nesting depth
    Adapter := TGuideInput.Create(Input,Cancel);
    OleCheck(Reader.SetInput(Adapter));
    InProgramme := False; RootSeen := False; Field := ''; Text := ''; SeenProgrammes := 0;
    while True do
    begin
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('Guide import cancelled.');
      HR := Reader.Read(NodeType); if HR=S_FALSE then Break; OleCheck(HR);
      OleCheck(Reader.GetDepth(Depth));
      // XmlLite reports the open-element depth on closing tags.
      if (NodeType = 15) and (Depth > 0) then Dec(Depth);
      if NodeType=10 then raise EConvertError.Create('XMLTV DTDs are prohibited.');
      if (NodeType=1) or (NodeType=15) then
      begin
        OleCheck(Reader.GetLocalName(P,Count));
        if Count>128 then raise EConvertError.Create('XMLTV element name limit exceeded.');
        SetString(Name,P,Count);
        if (NodeType=1) and (Depth=0) then
        begin
          if RootSeen or (Name<>'tv') then raise EConvertError.Create('Invalid XMLTV root.');
          OleCheck(Reader.GetNamespaceUri(P,Count));
          if Count<>0 then raise EConvertError.Create('Unsupported XMLTV namespace.');
          RootSeen := True;
        end
        else if (NodeType=1) and (Depth=1) and (Name='programme') then
        begin
          Inc(SeenProgrammes);
          if SeenProgrammes>1000000 then raise EConvertError.Create('XMLTV programme count limit exceeded.');
          Item := Default(TProgramme); Channel := Attribute('channel');
          var StopText:=Attribute('stop');StopMissing:=Trim(StopText)='';
          ValidTime:=XMLTVTime(Attribute('start'),Item.StartUTC);
          if not StopMissing then ValidTime:=ValidTime and XMLTVTime(StopText,Item.EndUTC) and (Item.EndUTC>Item.StartUTC);
          InProgramme := not Reader.IsEmptyElement; Field := ''; Text := '';
        end
        else if InProgramme and (NodeType=1) and (Depth=2) and
          ((Name='title') or (Name='desc') or (Name='category') or (Name='episode-num')) then
        begin
          Field := Name; Text := '';
          if Name='episode-num' then PendingEpisodeSystem := Attribute('system');
          if Reader.IsEmptyElement then EndField;
        end
        else if InProgramme and (NodeType=15) and (Depth=2) then EndField
        else if InProgramme and (NodeType=15) and (Depth=1) and (Name='programme') then
        begin
          CompleteProgramme;
          InProgramme := False; Field := '';
        end;
      end
      else if InProgramme and (Field<>'') and
        ((NodeType=3) or (NodeType=4) or (NodeType=13) or (NodeType=14)) then AppendField;
    end;
    if not RootSeen or InProgramme then raise EConvertError.Create('Incomplete XMLTV document.');
    if (SeenProgrammes>0) and (Result=0) then
      raise EConvertError.Create('The guide contains no supported complete programme intervals.');
  finally
    Reader := nil; Adapter := nil; Budget := nil;Pending.Free;
    if Module<>0 then FreeLibrary(Module);
    if (Initialized=S_OK) or (Initialized=S_FALSE) then CoUninitialize;
  end;
end;

function ReadXMLTVFile(const FileName:string; const Publish:TProc<string,TProgramme>;
  const Cancel:TFunc<Boolean>):Integer;
var Input:TFileStream; Header:array[0..5] of Byte; Count:Integer; Compressed:TZDecompressionStream;
begin
  Input := TFileStream.Create(FileName,fmOpenRead or fmShareDenyWrite);
  try
    if Input.Size>512*Int64(1024)*1024 then raise EConvertError.Create('Guide file size limit exceeded.');
    Count := Input.Read(Header,Length(Header)); Input.Position := 0;
    if (Count>=2) and (Header[0]=$1F) and (Header[1]=$8B) then
    begin
      Compressed := TZDecompressionStream.Create(Input,31);
      try Result := ReadXMLTVStream(Compressed,Publish,Cancel);
      finally Compressed.Free; end;
    end
    else if (Count=6) and (Header[0]=$FD) and (Header[1]=$37) and (Header[2]=$7A) and
      (Header[3]=$58) and (Header[4]=$5A) and (Header[5]=0) then
    begin
      var XZ:=TIPTVXZStream.Create(Input,Cancel);
      try
        Result:=ReadXMLTVStream(XZ,Publish,Cancel);
        XZ.ValidateEnd; // validate footer/checks before a new EPG generation can commit
      finally XZ.Free;end;
    end
    else Result := ReadXMLTVStream(Input,Publish,Cancel);
  finally Input.Free; end;
end;

procedure Normalize(Items: TList<TProgramme>);
begin
  for var I := Items.Count-1 downto 0 do
    if (Items[I].Title='') or (Items[I].EndUTC<=Items[I].StartUTC) then Items.Delete(I);
  Items.Sort(TComparer<TProgramme>.Construct(
    function(const A,B:TProgramme):Integer
    begin
      Result := CompareValue(A.StartUTC,B.StartUTC);
      if Result=0 then Result := CompareValue(A.EndUTC,B.EndUTC);
      if Result=0 then Result := CompareStr(A.Title,B.Title);
    end));
  for var I := Items.Count-1 downto 1 do
    if (Items[I].StartUTC=Items[I-1].StartUTC) and
       (Items[I].EndUTC=Items[I-1].EndUTC) and (Items[I].Title=Items[I-1].Title) then
      Items.Delete(I);
end;

function ProviderText(const S: string; Encoded: Boolean): string;
begin
  Result := Copy(S,1,16384);
  if not Encoded then Exit;
  if not TRegEx.IsMatch(Result,'^[A-Za-z0-9+/]+={0,2}$') or (Length(Result) mod 4<>0) then Exit;
  try
    var Decoded := TNetEncoding.Base64.Decode(Result);
    // Some Xtream-compatible panels return plain text rather than base64.
    if (Decoded<>'') and not TRegEx.IsMatch(Decoded,'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFD]') then
      Result := Decoded;
  except end;
end;

function ProviderProgrammeRows(Root: TJSONValue; const ChannelID: string): TJSONArray;
var Rows: TJSONValue;
begin
  Result := nil;
  if Root=nil then Exit;
  Rows := Root;
  if not (Rows is TJSONArray) then
  begin
    Rows := Root.FindValue('epg_listings');
    if Rows=nil then Rows := Root.FindValue('js.data');
    if Rows=nil then Rows := Root.FindValue('js');
  end;
  // get_epg_info returns a channel-keyed object. Look up the literal key:
  // dotted identifiers must not be interpreted as a JSON property path.
  if (Rows is TJSONObject) and (ChannelID<>'') then
    Rows := TJSONObject(Rows).GetValue(ChannelID);
  if Rows is TJSONArray then Result := TJSONArray(Rows);
end;

function TryParseProviderProgrammes(Root: TJSONValue; EncodedText: Boolean;
  out Items: TArray<TProgramme>; const ChannelID: string): Boolean;
var Rows: TJSONArray; Entries: TList<TProgramme>; A,B:Int64; P:TProgramme;
begin
  Items := nil;
  Rows := ProviderProgrammeRows(Root,ChannelID);
  Result := Rows<>nil;
  if not Result then Exit;
  Entries := TList<TProgramme>.Create;
  try
    for var Row in Rows do
    begin
      if not (Row is TJSONObject) then Continue;
      // Compatibility bulk arrays may contain several channels. Never mix
      // one channel's guide into another channel's cache.
      var RowChannel := Row.GetValue<string>('ch_id',Row.GetValue<string>('channel_id',''));
      if (ChannelID<>'') and (RowChannel<>'') and (RowChannel<>ChannelID) then Continue;
      A := StrToInt64Def(ProviderJSONText(Row,'start_timestamp'),0);
      B := StrToInt64Def(ProviderJSONText(Row,'stop_timestamp'),0);
      if B=0 then B := StrToInt64Def(ProviderJSONText(Row,'end_timestamp'),0);
      // Do not guess the provider timezone from an unqualified date string.
      if (A<=0) or (B<=A) or (B>253402300799) then Continue;
      P := Default(TProgramme);
      P.StartUTC := UnixToDateTime(A,True);
      P.EndUTC := UnixToDateTime(B,True);
      P.Title := ProviderText(Row.GetValue<string>('title',Row.GetValue<string>('name','')),EncodedText);
      P.Description := ProviderText(Row.GetValue<string>('description',Row.GetValue<string>('descr','')),EncodedText);
      if P.Title<>'' then Entries.Add(P);
      if Entries.Count>=20000 then Break;
    end;
    Normalize(Entries);
    Items := Entries.ToArray;
  finally Entries.Free; end;
end;

function ParseProviderProgrammes(Root: TJSONValue; EncodedText: Boolean): TArray<TProgramme>;
begin
  TryParseProviderProgrammes(Root,EncodedText,Result);
end;

function MergeProgrammeSchedules(const Preferred, Supplemental: TArray<TProgramme>): TArray<TProgramme>;
var Entries: TList<TProgramme>; Seen: TDictionary<Int64,Byte>;
  procedure AddItems(const Values: TArray<TProgramme>);
  begin
    for var Item in Values do
    begin
      if (Item.Title='') or (Item.EndUTC<=Item.StartUTC) then Continue;
      var Stamp := DateTimeToUnix(Item.StartUTC,True);
      if Seen.ContainsKey(Stamp) then Continue;
      Seen.Add(Stamp,0);
      Entries.Add(Item);
    end;
  end;
begin
  Entries := TList<TProgramme>.Create;
  Seen := TDictionary<Int64,Byte>.Create;
  try
    // The full guide owns duplicate start times; a short response only fills
    // missing slots. Normalize afterwards so provider order cannot leak out.
    AddItems(Preferred);
    AddItems(Supplemental);
    Normalize(Entries);
    Result := Entries.ToArray;
  finally Seen.Free; Entries.Free; end;
end;

constructor TProgrammeGuide.Create;
begin
  inherited;
  FChannels := TObjectDictionary<string,TList<TProgramme>>.Create([doOwnsValues]);
  FChannelOrder := TList<string>.Create;
end;

destructor TProgrammeGuide.Destroy;
begin
  FChannelOrder.Free; FChannels.Free;
  inherited;
end;

procedure TProgrammeGuide.Clear;
begin
  FChannels.Clear; FChannelOrder.Clear; FProgrammeCount := 0; FMemoryBytes := 0;
end;

function ProgrammeBytes(const Item:TProgramme):Int64;
begin
  Result := 128+2*Int64(Length(Item.Title)+Length(Item.Description)+Length(Item.Category)+
    Length(Item.EpisodeID)+Length(Item.EpisodeSystem));
end;

procedure TProgrammeGuide.RecountCache;
begin
  FChannelOrder.Clear; FProgrammeCount := 0; FMemoryBytes := 0;
  for var Pair in FChannels do
  begin
    FChannelOrder.Add(Pair.Key); Inc(FProgrammeCount,Pair.Value.Count);
    for var Item in Pair.Value do Inc(FMemoryBytes,ProgrammeBytes(Item));
  end;
end;

procedure TProgrammeGuide.ReplaceChannel(const ChannelID:string; const Items:TArray<TProgramme>);
var L,Previous:TList<TProgramme>; NewBytes:Int64;
begin
  if ChannelID='' then Exit;
  L := TList<TProgramme>.Create; NewBytes := 0;
  try
    for var Item in Items do
    begin
      var Size := ProgrammeBytes(Item);
      if (L.Count>=20000) or (NewBytes+Size>32*Int64(1024)*1024) then Break;
      L.Add(Item); Inc(NewBytes,Size);
    end;
    Normalize(L); NewBytes := 0;
    for var Item in L do Inc(NewBytes,ProgrammeBytes(Item));
    if FChannels.TryGetValue(ChannelID,Previous) then
    begin
      Dec(FProgrammeCount,Previous.Count);
      for var Item in Previous do Dec(FMemoryBytes,ProgrammeBytes(Item));
      FChannels.Remove(ChannelID); FChannelOrder.Remove(ChannelID);
    end;
    while (FChannelOrder.Count>0) and ((FChannels.Count>=64) or
      (FProgrammeCount+L.Count>32000) or (FMemoryBytes+NewBytes>32*Int64(1024)*1024)) do
    begin
      var Key := FChannelOrder[0]; FChannelOrder.Delete(0);
      if FChannels.TryGetValue(Key,Previous) then
      begin
        Dec(FProgrammeCount,Previous.Count);
        for var Item in Previous do Dec(FMemoryBytes,ProgrammeBytes(Item));
        FChannels.Remove(Key);
      end;
    end;
    Inc(FProgrammeCount,L.Count); Inc(FMemoryBytes,NewBytes); FChannelOrder.Add(ChannelID);
    FChannels.AddOrSetValue(ChannelID,L); L := nil;
  finally L.Free; end;
end;

function TProgrammeGuide.ChannelProgrammes(const ChannelID: string): TArray<TProgramme>;
var L:TList<TProgramme>;
begin
  Result := nil;
  if FChannels.TryGetValue(ChannelID,L) then Result := L.ToArray;
end;

procedure TProgrammeGuide.LoadXML(const Content:string);
var Input:TStringStream;
begin
  if Length(Content)>32*1024*1024 then raise EConvertError.Create('XMLTV string size limit exceeded.');
  Input := TStringStream.Create(Content,TEncoding.UTF8);
  try LoadStream(Input); finally Input.Free; end;
end;

procedure TProgrammeGuide.LoadStream(Input:TStream);
var Parsed:TObjectDictionary<string,TList<TProgramme>>; Count:Integer; MemoryBytes:Int64;
begin
  Parsed := TObjectDictionary<string,TList<TProgramme>>.Create([doOwnsValues]); Count := 0; MemoryBytes := 0;
  try
    ReadXMLTVStream(Input,
      procedure(Channel:string; Item:TProgramme)
      var Entries:TList<TProgramme>;
      begin
        Inc(Count);
        // The compatibility memory view is bounded; the persistent store has
        // no all-channel in-memory copy and should be used for large guides.
        Inc(MemoryBytes,2*Int64(Length(Channel)+Length(Item.Title)+Length(Item.Description))+256);
        if (Count>100000) or (MemoryBytes>64*Int64(1024)*1024) then raise EConvertError.Create('Guide memory view limit exceeded; use indexed import.');
        if not Parsed.TryGetValue(Channel,Entries) then
        begin Entries := TList<TProgramme>.Create; Parsed.Add(Channel,Entries); end;
        Entries.Add(Item);
      end);
    for var Entries in Parsed.Values do Normalize(Entries);
    FChannels.Free; FChannels := Parsed; Parsed := nil; RecountCache;
  finally Parsed.Free; end;
end;

procedure TProgrammeGuide.LoadFile(const FileName:string);
var Parsed:TProgrammeGuide;
begin
  Parsed := TProgrammeGuide.Create;
  try
    var Count := 0; var MemoryBytes:Int64 := 0;
    ReadXMLTVFile(FileName,
      procedure(Channel:string; Item:TProgramme)
      var Entries:TList<TProgramme>;
      begin
        Inc(Count);
        Inc(MemoryBytes,2*Int64(Length(Channel)+Length(Item.Title)+Length(Item.Description))+256);
        if (Count>100000) or (MemoryBytes>64*Int64(1024)*1024) then raise EConvertError.Create('Guide memory view limit exceeded; use indexed import.');
        if not Parsed.FChannels.TryGetValue(Channel,Entries) then
        begin Entries := TList<TProgramme>.Create; Parsed.FChannels.Add(Channel,Entries); end;
        Entries.Add(Item);
      end);
    for var Entries in Parsed.FChannels.Values do Normalize(Entries);
    var Previous := FChannels; FChannels := Parsed.FChannels; Parsed.FChannels := Previous;
    RecountCache;
  finally Parsed.Free; end;
end;

function TProgrammeGuide.Describe(const ChannelID: string; NowUTC: TDateTime): string;
var Entries:TList<TProgramme>; Count:Integer;
begin
  Result := ''; Count := 0;
  if not FChannels.TryGetValue(ChannelID,Entries) then Exit;
  for var Item in Entries do
    if Item.EndUTC>NowUTC then
    begin
      Result := Result+FormatDateTime('ddd hh:nn',TTimeZone.Local.ToLocalTime(Item.StartUTC))+
        '  '+Item.Title+sLineBreak;
      Inc(Count); if Count=5 then Break;
    end;
end;

function TProgrammeGuide.GetCurrentProgram(const ChannelID: string; NowUTC:TDateTime):TEPGCurrentInfo;
var Entries:TList<TProgramme>; Current,Next:Integer; Item:TProgramme;
begin
  Result := Default(TEPGCurrentInfo);
  if not FChannels.TryGetValue(ChannelID,Entries) then Exit;
  Current := -1; Next := -1;
  for var I := 0 to Entries.Count-1 do
  begin
    Item := Entries[I];
    if Item.StartUTC>NowUTC then Break;
    if Item.EndUTC>NowUTC then Current := I;
  end;
  var NextBoundary := NowUTC;
  if Current>=0 then
  begin
    Item := Entries[Current]; NextBoundary := Item.EndUTC;
    Result.HasProgram := True;
    Result.CurrentTitle := Item.Title;
    Result.CurrentDescription := Item.Description;
    Result.CurrentStartLocal := TTimeZone.Local.ToLocalTime(Item.StartUTC);
    Result.CurrentEndLocal := TTimeZone.Local.ToLocalTime(Item.EndUTC);
    Result.ProgressPercent := EnsureRange(Round(100*(NowUTC-Item.StartUTC)/(Item.EndUTC-Item.StartUTC)),0,100);
  end;
  for var I := Current+1 to Entries.Count-1 do
    if (Entries[I].StartUTC>=NextBoundary) and (Entries[I].StartUTC>NowUTC) then
    begin Next := I; Break; end;
  if Next>=0 then
  begin
    Item := Entries[Next];
    Result.NextTitle := Item.Title;
    Result.NextStartLocal := TTimeZone.Local.ToLocalTime(Item.StartUTC);
    Result.NextEndLocal := TTimeZone.Local.ToLocalTime(Item.EndUTC);
  end;
end;

end.

