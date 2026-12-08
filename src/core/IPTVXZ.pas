unit IPTVXZ;

{$POINTERMATH ON}

interface

uses System.Classes, System.SysUtils, Winapi.Windows;

type
  // Streaming, per-instance decoder. The input is borrowed and must outlive
  // this stream. XZ integrity/footer and concatenated streams are checked.
  TIPTVXZStream=class(TStream)
  private
    FInput:TStream;
    FCancel:TFunc<Boolean>;
    FModule:HMODULE;
    FFileLease:THandle;
    FState:Pointer;
    FCreate:function(DictionaryBytes:Cardinal;InputLimit,OutputLimit:UInt64):Pointer;cdecl;
    FStep:function(State:Pointer;Input:PByte;InputBytes:Cardinal;Output:PByte;
      OutputBytes,Finish:Cardinal;out Consumed,Produced:Cardinal):Integer;cdecl;
    FDestroy:procedure(State:Pointer);cdecl;
    FBuffer:TBytes;
    FAt,FUsed:Integer;
    FEOF,FFinished:Boolean;
    FRead:Int64;
    FDeadline:UInt64;
    procedure Check;
    procedure LoadDecoder;
  public
    constructor Create(Input:TStream;const Cancel:TFunc<Boolean> = nil;
      DictionaryMiB:Integer=64;TimeoutMS:Cardinal=120000);
    destructor Destroy;override;
    function Read(var Buffer;Count:Longint):Longint;override;
    function Write(const Buffer;Count:Longint):Longint;override;
    function Seek(const Offset:Int64;Origin:TSeekOrigin):Int64;override;
    procedure ValidateEnd;
  end;

function IPTVXZRuntimePath:string;

implementation

uses System.IOUtils, System.Math, System.Hash;

{$I IPTVXZPins.inc}

function IPTVXZRuntimePath:string;
begin
  var Root:=ExtractFilePath(ParamStr(0));
  Result:=TPath.Combine(Root,'runtime\xz\iptvxz.dll');
  if TFile.Exists(Result) then Exit;
  {$IFDEF WIN64}
  Result:=TPath.Combine(Root,'runtime\xz\x64\iptvxz.dll');
  {$ELSE}
  Result:=TPath.Combine(Root,'runtime\xz\x86\iptvxz.dll');
  {$ENDIF}
end;

type TDecoderABI = function: Cardinal; cdecl;

procedure TIPTVXZStream.LoadDecoder;
begin
  var Path:=IPTVXZRuntimePath;
  FFileLease:=CreateFile(PChar(Path),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_EXISTING,
    FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT,0);
  if FFileLease=INVALID_HANDLE_VALUE then raise EConvertError.Create('XZ decoder runtime is unavailable.');
  var Info:TByHandleFileInformation;
  if not GetFileInformationByHandle(FFileLease,Info) or
    ((Info.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) or
    (Info.nFileSizeHigh<>0) or (Info.nFileSizeLow>2*1024*1024) or
    not SameText(THashSHA2.GetHashStringFromFile(Path),IPTVXZSHA256) then
    raise EConvertError.Create('XZ decoder integrity verification failed.');
  // The pinned DLL has only OS kernel imports and is held against writes
  // throughout use. No PATH/current-directory or downloaded-DLL search.
  FModule:=LoadLibraryEx(PChar(Path),0,LOAD_WITH_ALTERED_SEARCH_PATH);
  if FModule=0 then raise EConvertError.Create('XZ decoder architecture or dependencies are unavailable.');
  var ABI: TDecoderABI;
  @ABI :=GetProcAddress(FModule,'iptv_xz_abi');
  @FCreate :=GetProcAddress(FModule,'iptv_xz_create');
  @FStep :=GetProcAddress(FModule,'iptv_xz_step');
  @FDestroy :=GetProcAddress(FModule,'iptv_xz_destroy');
  if not Assigned(ABI) or not Assigned(FCreate) or not Assigned(FStep) or
    not Assigned(FDestroy) then raise EConvertError.Create('XZ decoder ABI is incomplete.');
  if ABI()<>1 then raise EConvertError.Create('XZ decoder ABI is unsupported.');
end;

constructor TIPTVXZStream.Create(Input:TStream;const Cancel:TFunc<Boolean>;
  DictionaryMiB:Integer;TimeoutMS:Cardinal);
begin
  inherited Create;FFileLease:=INVALID_HANDLE_VALUE;
  if (Input=nil) or (DictionaryMiB<1) or (DictionaryMiB>64) or
    (TimeoutMS<1000) or (TimeoutMS>600000) then
    raise EArgumentException.Create('Invalid XZ streaming limits.');
  FInput:=Input;FCancel:=Cancel;FDeadline:=GetTickCount64+TimeoutMS;
  Check;LoadDecoder;
  FState:=FCreate(Cardinal(DictionaryMiB)*1024*1024,512*UInt64(1024)*1024,512*UInt64(1024)*1024);
  if FState=nil then raise EOutOfMemory.Create('XZ decoder could not allocate its bounded state.');
  SetLength(FBuffer,65536);
end;

destructor TIPTVXZStream.Destroy;
begin
  if (FState<>nil) and Assigned(FDestroy) then FDestroy(FState);
  FState:=nil;
  if FModule<>0 then FreeLibrary(FModule);
  if FFileLease<>INVALID_HANDLE_VALUE then CloseHandle(FFileLease);
  inherited;
end;

procedure TIPTVXZStream.Check;
begin
  if Assigned(FCancel) and FCancel() then raise EAbort.Create('Guide import cancelled.');
  if GetTickCount64>=FDeadline then raise EConvertError.Create('XZ guide exceeded its decode time budget.');
end;

function TIPTVXZStream.Read(var Buffer;Count:Longint):Longint;
begin
  Result:=0;if Count<0 then raise EArgumentOutOfRangeException.Create('Invalid XZ read size.');
  while (Result<Count) and not FFinished do
  begin
    Check;
    if (FAt=FUsed) and not FEOF then
    begin
      FUsed:=FInput.Read(FBuffer[0],Length(FBuffer));FAt:=0;FEOF:=FUsed=0;
    end;
    var Consumed,Produced:Cardinal;
    var Status:=FStep(FState,@FBuffer[FAt],FUsed-FAt,
      PByte(NativeUInt(@Buffer)+NativeUInt(Result)),Min(Count-Result,65536),
      Ord(FEOF),Consumed,Produced);
    if (Consumed>Cardinal(FUsed-FAt)) or (Produced>Cardinal(Min(Count-Result,65536))) then
      raise EConvertError.Create('XZ decoder returned an invalid streaming length.');
    Inc(FAt,Integer(Consumed));Inc(Result,Integer(Produced));Inc(FRead,Produced);
    if Status<0 then raise EConvertError.Create('XZ guide failed integrity, format or memory limits ('+IntToStr(Status)+').');
    if Status=1 then FFinished:=True
    else if (Consumed=0) and (Produced=0) and FEOF then
      raise EConvertError.Create('XZ guide is truncated.');
  end;
end;

function TIPTVXZStream.Write(const Buffer;Count:Longint):Longint;
begin raise EStreamError.Create('XZ input stream is read-only.');end;

function TIPTVXZStream.Seek(const Offset:Int64;Origin:TSeekOrigin):Int64;
begin
  if (Origin=soCurrent) and (Offset=0) then Exit(FRead);
  raise EStreamError.Create('XZ input stream is forward-only.');
end;

procedure TIPTVXZStream.ValidateEnd;
begin
  var Buffer:array[0..65535] of Byte;
  while not FFinished do Read(Buffer,SizeOf(Buffer));
end;

end.
