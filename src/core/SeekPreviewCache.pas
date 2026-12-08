unit SeekPreviewCache;

interface

uses System.SysUtils;

type
  TSeekPreviewCacheKind = (pckImage, pckFrame);
  // Worker-only fixed-slot cache. DPAPI protects contents and key metadata.
  // It has no index/URL log and never enumerates a user's media directory.
  TSeekPreviewDiskCache = class
  private
    FRoot: string;
    FDirectoryHandles: TArray<NativeUInt>;
    FReady: Boolean;
    FWriteMutex: NativeUInt;
    function SlotPath(Kind: TSeekPreviewCacheKind; const Key: string): string;
  public
    constructor Create(const Directory: string);
    destructor Destroy; override;
    function Read(Kind: TSeekPreviewCacheKind; const Key: string; out Data: TBytes): Boolean;
    procedure Write(Kind: TSeekPreviewCacheKind; const Key: string;
      const Data: TBytes; LifetimeSeconds: Integer);
  end;

const
  SeekPreviewImageByteLimit = 4 * 1024 * 1024;
  SeekPreviewCacheImageSlots = 8;
  SeekPreviewCacheFrameSlots = 128;

implementation

uses IPTVSecrets, Winapi.Windows, System.IOUtils, System.Classes, System.Hash, SeekPreviewModel;

const
  CacheHeaderBytes = 4 + 1 + 8 + 8 + 64 + 4;
  CacheEncryptedOverhead = 4096;
  CacheMagic: array[0..3] of Byte = (83,80,67,49); // SPC1
  CacheEntropy: array[0..13] of Byte = (83,101,101,107,80,114,101,118,105,101,119,45,118,49);

type
  TPreviewCryptBlob = record Size: DWORD; Data: PByte; end;

function PreviewCryptProtect(var Input:TPreviewCryptBlob; Description:PWideChar;
  Entropy,Reserved,Prompt:Pointer; Flags:DWORD; var Output:TPreviewCryptBlob):BOOL;stdcall;
  external 'crypt32.dll' name 'CryptProtectData';
function PreviewCryptUnprotect(var Input:TPreviewCryptBlob; Description,Entropy,
  Reserved,Prompt:Pointer; Flags:DWORD; var Output:TPreviewCryptBlob):BOOL;stdcall;
  external 'crypt32.dll' name 'CryptUnprotectData';

function UTCFileTime: UInt64;
var Value: TFileTime;
begin
  GetSystemTimeAsFileTime(Value);
  Result := (UInt64(Value.dwHighDateTime) shl 32) or Value.dwLowDateTime;
end;

function KeyValid(const Key: string): Boolean;
begin
  Result := Length(Key) = 64;
  if Result then for var C in Key do
    if not CharInSet(C, ['0'..'9','a'..'f','A'..'F']) then Exit(False);
end;

function KindLimit(Kind: TSeekPreviewCacheKind): Integer;
begin
  if Kind = pckImage then Result := SeekPreviewImageByteLimit
  else Result := SeekPreviewWidth * SeekPreviewHeight * 4;
end;

function CryptBytes(const Data:TBytes; Protect:Boolean; out ResultBytes:TBytes):Boolean;
var Input,Output,Entropy:TPreviewCryptBlob; Success:BOOL;
begin
  Result:=False; ResultBytes:=nil;
  if (Length(Data)=0) or (Length(Data)>SeekPreviewImageByteLimit+CacheHeaderBytes+CacheEncryptedOverhead) then Exit;
  Input.Size:=Length(Data);Input.Data:=@Data[0];Output:=Default(TPreviewCryptBlob);
  Entropy.Size:=Length(CacheEntropy);Entropy.Data:=@CacheEntropy[0];
  if Protect then Success:=PreviewCryptProtect(Input,nil,@Entropy,nil,nil,1,Output)
  else Success:=PreviewCryptUnprotect(Input,nil,@Entropy,nil,nil,1,Output);
  if not Success then Exit;
  try
    if (Output.Size=0) or (Output.Size>SeekPreviewImageByteLimit+CacheHeaderBytes+CacheEncryptedOverhead) then Exit;
    SetLength(ResultBytes,Output.Size);Move(Output.Data^,ResultBytes[0],Output.Size);Result:=True;
  finally
    if Output.Data<>nil then begin SecureZeroMemory(Output.Data,Output.Size);LocalFree(HLOCAL(Output.Data));end;
  end;
end;

constructor TSeekPreviewDiskCache.Create(const Directory:string);
var Current,Parent,RootPath:string; Attributes:DWORD; Handle:THandle; Info:TByHandleFileInformation;
  Existing:TArray<string>;
begin
  inherited Create;
  try
    FRoot:=ExcludeTrailingPathDelimiter(TPath.GetFullPath(Directory));
    if (FRoot='') or (Length(FRoot)>2048) or FRoot.Contains(#0) then Exit;
    // Refuse existing junctions before creating children. Afterwards retain
    // directory handles without FILE_SHARE_DELETE, including every ancestor.
    Current:=FRoot;RootPath:=ExcludeTrailingPathDelimiter(TPath.GetPathRoot(FRoot));
    for var Depth:=0 to 63 do
    begin
      Attributes:=GetFileAttributes(PChar(Current));
      if (Attributes<>INVALID_FILE_ATTRIBUTES) and
        (((Attributes and FILE_ATTRIBUTE_REPARSE_POINT)<>0) or
         ((Attributes and FILE_ATTRIBUTE_DIRECTORY)=0)) then Exit;
      Existing:=Existing+[Current];
      if SameText(ExcludeTrailingPathDelimiter(Current),RootPath) then Break;
      Parent:=ExcludeTrailingPathDelimiter(ExtractFileDir(Current));
      if (Parent='') or SameText(Parent,Current) then Break;
      Current:=Parent;
      if Depth=63 then Exit;
    end;
    if not ForceDirectories(FRoot) then Exit;
    for var Path in Existing do
    begin
      Handle:=CreateFile(PChar(Path),FILE_READ_ATTRIBUTES,FILE_SHARE_READ or FILE_SHARE_WRITE,
        nil,OPEN_EXISTING,FILE_FLAG_BACKUP_SEMANTICS or FILE_FLAG_OPEN_REPARSE_POINT,0);
      if Handle=INVALID_HANDLE_VALUE then Exit;
      if not GetFileInformationByHandle(Handle,Info) or
        ((Info.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT)<>0) or
        ((Info.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY)=0) then
      begin CloseHandle(Handle);Exit;end;
      FDirectoryHandles:=FDirectoryHandles+[NativeUInt(Handle)];
    end;
    FWriteMutex:=NativeUInt(CreateMutex(nil,False,PChar('Local\VLCModernPreviewCache-'+THashSHA2.GetHashString(LowerCase(FRoot)))));
    FReady:=FWriteMutex<>0;
  except FReady:=False;end;
end;

destructor TSeekPreviewDiskCache.Destroy;
begin
  for var Handle in FDirectoryHandles do CloseHandle(THandle(Handle));
  if FWriteMutex<>0 then CloseHandle(THandle(FWriteMutex));
  inherited;
end;

function TSeekPreviewDiskCache.SlotPath(Kind:TSeekPreviewCacheKind;const Key:string):string;
var Number:UInt64; Slots:Integer; Prefix:string;
begin
  Result:=''; if not FReady or not KeyValid(Key) then Exit;
  Number:=StrToUInt64('$'+Copy(Key,1,8));
  if Kind=pckImage then begin Slots:=SeekPreviewCacheImageSlots;Prefix:='image-';end
  else begin Slots:=SeekPreviewCacheFrameSlots;Prefix:='frame-';end;
  Result:=TPath.Combine(FRoot,Prefix+UIntToStr(Number mod UInt64(Slots))+'.cache');
end;

function TSeekPreviewDiskCache.Read(Kind:TSeekPreviewCacheKind;const Key:string;out Data:TBytes):Boolean;
var FileName,StoredKey:string; Handle:THandle; Info:TByHandleFileInformation;
  Cipher,Clear:TBytes; ReadCount,DataSize:DWORD; Created,Expires,NowValue:UInt64;
begin
  Result:=False;Data:=nil;Handle:=INVALID_HANDLE_VALUE;Clear:=nil;
  try
    try
      FileName:=SlotPath(Kind,Key);if FileName='' then Exit;
      Handle:=CreateFile(PChar(FileName),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT or FILE_FLAG_SEQUENTIAL_SCAN,0);
      if Handle=INVALID_HANDLE_VALUE then Exit;
      if not GetFileInformationByHandle(Handle,Info) or
        ((Info.dwFileAttributes and (FILE_ATTRIBUTE_REPARSE_POINT or FILE_ATTRIBUTE_DIRECTORY))<>0) or
        (Info.nFileSizeHigh<>0) or (Info.nFileSizeLow=0) or
        (Info.nFileSizeLow>Cardinal(KindLimit(Kind)+CacheHeaderBytes+CacheEncryptedOverhead)) then Exit;
      SetLength(Cipher,Info.nFileSizeLow);
      if not ReadFile(Handle,Cipher[0],Length(Cipher),ReadCount,nil) or (ReadCount<>Cardinal(Length(Cipher))) then Exit;
      if not CryptBytes(Cipher,False,Clear) or (Length(Clear)<CacheHeaderBytes) then Exit;
      if not CompareMem(@Clear[0],@CacheMagic[0],4) or (Clear[4]<>Ord(Kind)) then Exit;
      Move(Clear[5],Created,8);Move(Clear[13],Expires,8);NowValue:=UTCFileTime;
      if (Created>NowValue+UInt64(300)*10000000) or (Expires<=NowValue) or
        (Expires<Created) or (Expires-Created>UInt64(7*24*3600)*10000000) then Exit;
      StoredKey:=TEncoding.ASCII.GetString(Clear,21,64);
      if StoredKey<>Key then Exit;
      Move(Clear[85],DataSize,4);
      if (DataSize=0) or (DataSize>Cardinal(KindLimit(Kind))) or
        (Length(Clear)<>CacheHeaderBytes+Integer(DataSize)) then Exit;
      if (Kind=pckFrame) and (DataSize<>SeekPreviewWidth*SeekPreviewHeight*4) then Exit;
      Data:=Copy(Clear,CacheHeaderBytes,DataSize);Result:=True;
    except Data:=nil;Result:=False;end;
  finally
    if Handle<>INVALID_HANDLE_VALUE then CloseHandle(Handle);
    if Length(Clear)>0 then SecureZeroMemory(@Clear[0],Length(Clear));
  end;
end;

procedure TSeekPreviewDiskCache.Write(Kind:TSeekPreviewCacheKind;const Key:string;
  const Data:TBytes;LifetimeSeconds:Integer);
var FileName,Temporary:string; Handle:THandle; Clear,Cipher,KeyBytes:TBytes;
  Created,Expires:UInt64; Size,Written,WaitResult:DWORD; Locked:Boolean;
begin
  Handle:=INVALID_HANDLE_VALUE;Clear:=nil;Temporary:='';Locked:=False;
  try
    try
      FileName:=SlotPath(Kind,Key);
      if (FileName='') or (Length(Data)=0) or (Length(Data)>KindLimit(Kind)) or
        (LifetimeSeconds<1) or (LifetimeSeconds>7*24*3600) then Exit;
      if (Kind=pckFrame) and (Length(Data)<>SeekPreviewWidth*SeekPreviewHeight*4) then Exit;
      Created:=UTCFileTime;Expires:=Created+UInt64(LifetimeSeconds)*10000000;
      KeyBytes:=TEncoding.ASCII.GetBytes(Key);Size:=Length(Data);
      SetLength(Clear,CacheHeaderBytes+Length(Data));
      Move(CacheMagic[0],Clear[0],4);Clear[4]:=Ord(Kind);
      Move(Created,Clear[5],8);Move(Expires,Clear[13],8);Move(KeyBytes[0],Clear[21],64);
      Move(Size,Clear[85],4);Move(Data[0],Clear[CacheHeaderBytes],Length(Data));
      if not CryptBytes(Clear,True,Cipher) then Exit;
      WaitResult:=WaitForSingleObject(THandle(FWriteMutex),0);
      if (WaitResult<>WAIT_OBJECT_0) and (WaitResult<>WAIT_ABANDONED) then Exit;
      Locked:=True;Temporary:=FileName+'.pending';DeleteFile(PChar(Temporary));
      Handle:=CreateFile(PChar(Temporary),GENERIC_WRITE,0,nil,CREATE_NEW,
        FILE_ATTRIBUTE_TEMPORARY or FILE_FLAG_OPEN_REPARSE_POINT,0);
      if Handle=INVALID_HANDLE_VALUE then Exit;
      if not WriteFile(Handle,Cipher[0],Length(Cipher),Written,nil) or
        (Written<>Cardinal(Length(Cipher))) or not FlushFileBuffers(Handle) then Exit;
      CloseHandle(Handle);Handle:=INVALID_HANDLE_VALUE;
      if MoveFileEx(PChar(Temporary),PChar(FileName),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then Temporary:='';
    except // Cache failure never changes playback or preview admission.
    end;
  finally
    if Handle<>INVALID_HANDLE_VALUE then CloseHandle(Handle);
    if Temporary<>'' then DeleteFile(PChar(Temporary));
    if Locked then ReleaseMutex(THandle(FWriteMutex));
    if Length(Clear)>0 then SecureZeroMemory(@Clear[0],Length(Clear));
  end;
end;

end.
