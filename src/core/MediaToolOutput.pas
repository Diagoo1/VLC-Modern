unit MediaToolOutput;

interface

uses System.SysUtils;

type
  // An owned sibling staging file. Caller must join its producer and validate
  // actual media streams before Commit. Never replaces an existing user file.
  TAtomicMediaOutput = class
  private
    FDestination, FTemporary: string;
    FMaximumBytes: Int64;
    FCommitted: Boolean;
  public
    constructor Create(const Destination: string; MaximumBytes: Int64);
    destructor Destroy; override;
    function Bytes: Int64;
    procedure CheckQuota;
    procedure Commit;
    property TemporaryPath: string read FTemporary;
    property Destination: string read FDestination;
  end;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils;

constructor TAtomicMediaOutput.Create(const Destination:string;MaximumBytes:Int64);
begin
  inherited Create;
  if (Destination='') or Destination.Contains(#0) or Destination.Contains('://') or
    (MaximumBytes<1) or (MaximumBytes>Int64(2)*1024*1024*1024*1024) then
    raise EArgumentException.Create('Invalid media output');
  FDestination:=TPath.GetFullPath(Destination);FMaximumBytes:=MaximumBytes;
  if FileExists(FDestination) or DirectoryExists(FDestination) then
    raise EInOutError.Create('The destination already exists');
  var Folder:=ExtractFileDir(FDestination);
  if not DirectoryExists(Folder) then raise EInOutError.Create('The destination folder is unavailable');
  var Extension:=ExtractFileExt(FDestination);
  FTemporary:=TPath.Combine(Folder,'.vlc-media-'+TGUID.NewGuid.ToString+Extension);
  var Handle:=CreateFile(PChar(FTemporary),GENERIC_WRITE,0,nil,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,0);
  if Handle=INVALID_HANDLE_VALUE then RaiseLastOSError;
  CloseHandle(Handle);
end;

destructor TAtomicMediaOutput.Destroy;
begin
  if not FCommitted and (FTemporary<>'') then System.SysUtils.DeleteFile(FTemporary);
  inherited;
end;

function TAtomicMediaOutput.Bytes:Int64;
var Data:TWin32FileAttributeData;
begin
  Result:=-1;
  var Path:=FTemporary;if FCommitted then Path:=FDestination;
  if not GetFileAttributesEx(PChar(Path),GetFileExInfoStandard,@Data) then Exit;
  if ((Data.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) or
    (Data.nFileSizeHigh>Cardinal(High(Int64) shr 32)) then Exit;
  Result:=(Int64(Data.nFileSizeHigh) shl 32) or Data.nFileSizeLow;
end;

procedure TAtomicMediaOutput.CheckQuota;
begin
  var Count:=Bytes;
  if (Count<0) or (Count>FMaximumBytes) then raise EWriteError.Create('Media output quota exceeded');
end;

procedure TAtomicMediaOutput.Commit;
begin
  if FCommitted then raise EInvalidOperation.Create('Media output already committed');
  CheckQuota;
  if Bytes<=0 then raise EWriteError.Create('Media output is empty');
  var Handle:=CreateFile(PChar(FTemporary),GENERIC_READ or GENERIC_WRITE,FILE_SHARE_READ,nil,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
  if Handle=INVALID_HANDLE_VALUE then RaiseLastOSError;
  try if not FlushFileBuffers(Handle) then RaiseLastOSError;finally CloseHandle(Handle);end;
  // Omit MOVEFILE_REPLACE_EXISTING. A racing destination remains the user's file.
  if not MoveFileEx(PChar(FTemporary),PChar(FDestination),MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
  FCommitted:=True;
end;

end.
