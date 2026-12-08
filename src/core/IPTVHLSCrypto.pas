unit IPTVHLSCrypto;

interface

uses System.SysUtils;

// RFC 8216 identity AES-128 only. Uses Windows CNG (Windows Vista+), never a
// DRM/CDM key system. The 16-byte key is provided by the authorized HLS fetch.
procedure DecryptIPTVAES128File(const Ciphertext,Plaintext:string;
  const Key,IV:TBytes;const Cancel:TFunc<Boolean>);
function IPTVHLSSequenceIV(Sequence:Int64):TBytes;
function ParseIPTVHLSIV(const Text:string):TBytes;

implementation

uses IPTVSecrets, Winapi.Windows, System.Classes, System.IOUtils, System.Math, System.RegularExpressions;

function HLSBCryptOpen(out Algorithm:Pointer;Name,ProviderName:PWideChar;Flags:Cardinal):LongInt;stdcall;
  external 'bcrypt.dll' name 'BCryptOpenAlgorithmProvider';
function HLSBCryptClose(Algorithm:Pointer;Flags:Cardinal):LongInt;stdcall;
  external 'bcrypt.dll' name 'BCryptCloseAlgorithmProvider';
function HLSBCryptSet(Algorithm:Pointer;Name:PWideChar;Data:PByte;Size,Flags:Cardinal):LongInt;stdcall;
  external 'bcrypt.dll' name 'BCryptSetProperty';
function HLSBCryptGet(Algorithm:Pointer;Name:PWideChar;Data:PByte;Size:Cardinal;out Used:Cardinal;Flags:Cardinal):LongInt;stdcall;
  external 'bcrypt.dll' name 'BCryptGetProperty';
function HLSBCryptKey(Algorithm:Pointer;out Key:Pointer;ObjectBuffer:PByte;ObjectBytes:Cardinal;
  Secret:PByte;SecretBytes,Flags:Cardinal):LongInt;stdcall;
  external 'bcrypt.dll' name 'BCryptGenerateSymmetricKey';
function HLSBCryptDestroy(Key:Pointer):LongInt;stdcall;
  external 'bcrypt.dll' name 'BCryptDestroyKey';
function HLSBCryptDecrypt(Key:Pointer;Input:PByte;InputBytes:Cardinal;Padding:Pointer;
  IV:PByte;IVBytes:Cardinal;Output:PByte;OutputBytes:Cardinal;out Used:Cardinal;Flags:Cardinal):LongInt;stdcall;
  external 'bcrypt.dll' name 'BCryptDecrypt';

function IPTVHLSSequenceIV(Sequence:Int64):TBytes;
begin
  if Sequence<0 then raise EConvertError.Create('hls-invalid-media-sequence');
  SetLength(Result,16);
  for var I:=0 to 7 do Result[15-I]:=Byte(UInt64(Sequence) shr (I*8));
end;

function ParseIPTVHLSIV(const Text:string):TBytes;
begin
  Result:=nil;
  if not TRegEx.IsMatch(Text,'\A0[xX][0-9a-fA-F]{1,32}\z') then
    raise EConvertError.Create('hls-invalid-aes-iv');
  var Hex:=Copy(Text,3,MaxInt);
  Hex:=StringOfChar('0',32-Length(Hex))+Hex;
  SetLength(Result,16);
  for var I:=0 to 15 do Result[I]:=StrToInt('$'+Copy(Hex,1+I*2,2));
end;

procedure DecryptIPTVAES128File(const Ciphertext,Plaintext:string;
  const Key,IV:TBytes;const Cancel:TFunc<Boolean>);
var Algorithm,KeyHandle:Pointer;ObjectBytes,Used:Cardinal;ObjectBuffer,InputBuffer,OutputBuffer,Vector:TBytes;
  Input:TFileStream;Output:THandleStream;OutputHandle:THandle;Succeeded:Boolean;
  procedure Check;
  begin if Assigned(Cancel) and Cancel() then raise EAbort.Create('hls-paused');end;
  procedure Checked(Status:LongInt);
  begin if Status<0 then raise EConvertError.Create('hls-aes-decryption-failed');end;
begin
  if (Length(Key)<>16) or (Length(IV)<>16) or not TPath.IsPathRooted(Ciphertext) or
    not TPath.IsPathRooted(Plaintext) or SameText(Ciphertext,Plaintext) then
    raise EArgumentException.Create('hls-invalid-aes-input');
  Algorithm:=nil;KeyHandle:=nil;Input:=nil;Output:=nil;OutputHandle:=INVALID_HANDLE_VALUE;Succeeded:=False;
  try
    Check;Checked(HLSBCryptOpen(Algorithm,'AES',nil,0));
    var Mode:UnicodeString:='ChainingModeCBC';
    Checked(HLSBCryptSet(Algorithm,'ChainingMode',PByte(PWideChar(Mode)),(Length(Mode)+1)*SizeOf(WideChar),0));
    Checked(HLSBCryptGet(Algorithm,'ObjectLength',@ObjectBytes,SizeOf(ObjectBytes),Used,0));
    if (Used<>SizeOf(ObjectBytes)) or (ObjectBytes=0) or (ObjectBytes>65536) then
      raise EConvertError.Create('hls-aes-object-limit');
    SetLength(ObjectBuffer,ObjectBytes);
    Checked(HLSBCryptKey(Algorithm,KeyHandle,@ObjectBuffer[0],ObjectBytes,@Key[0],16,0));
    Input:=TFileStream.Create(Ciphertext,fmOpenRead or fmShareDenyWrite);
    if (Input.Size=0) or (Input.Size mod 16<>0) or (Input.Size>64*Int64(1024)*1024) then
      raise EConvertError.Create('hls-invalid-aes-blocks');
    OutputHandle:=CreateFile(PChar(Plaintext),GENERIC_READ or GENERIC_WRITE,0,nil,
      CREATE_NEW,FILE_ATTRIBUTE_NORMAL,0);
    if OutputHandle=INVALID_HANDLE_VALUE then RaiseLastOSError;
    Output:=THandleStream.Create(OutputHandle);
    SetLength(InputBuffer,65536);SetLength(OutputBuffer,65552);Vector:=Copy(IV);
    while Input.Position<Input.Size do
    begin
      Check;
      var Count:=Integer(Min(Int64(Length(InputBuffer)),Input.Size-Input.Position));
      Input.ReadBuffer(InputBuffer[0],Count);
      var Last:=Input.Position=Input.Size;var Flags:Cardinal:=0;
      if Last then Flags:=1; // BCRYPT_BLOCK_PADDING: validate PKCS#7 on the final block.
      Checked(HLSBCryptDecrypt(KeyHandle,@InputBuffer[0],Count,nil,@Vector[0],16,
        @OutputBuffer[0],Length(OutputBuffer),Used,Flags));
      if Used>Cardinal(Count) then raise EConvertError.Create('hls-invalid-aes-output');
      if Used>0 then Output.WriteBuffer(OutputBuffer[0],Used);
      // Explicit chaining works on all CNG implementations, independent of
      // whether BCryptDecrypt also updates the supplied IV in-place.
      Move(InputBuffer[Count-16],Vector[0],16);
    end;
    Check;if Output.Size=0 then raise EConvertError.Create('hls-empty-decrypted-segment');
    if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    Succeeded:=True;
  finally
    Output.Free;Input.Free;
    if OutputHandle<>INVALID_HANDLE_VALUE then CloseHandle(OutputHandle);
    if KeyHandle<>nil then HLSBCryptDestroy(KeyHandle);
    if Algorithm<>nil then HLSBCryptClose(Algorithm,0);
    if Length(ObjectBuffer)>0 then SecureZeroMemory(@ObjectBuffer[0],Length(ObjectBuffer));
    if Length(InputBuffer)>0 then SecureZeroMemory(@InputBuffer[0],Length(InputBuffer));
    if Length(OutputBuffer)>0 then SecureZeroMemory(@OutputBuffer[0],Length(OutputBuffer));
    if Length(Vector)>0 then SecureZeroMemory(@Vector[0],Length(Vector));
    if not Succeeded and (OutputHandle<>INVALID_HANDLE_VALUE) then try TFile.Delete(Plaintext);except end;
  end;
end;

end.
