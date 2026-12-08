unit RemoteTLS;

{$ALIGN 8}

interface

uses Winapi.Windows,Winapi.WinSock2,System.SysUtils;

type
  TRemoteSecHandle=record Lower,Upper:NativeUInt;end;
  TRemoteTLSCredentials=class
  private
    FHandle:TRemoteSecHandle;
    FReady:Boolean;
    FCertificate:Pointer;
  public
    constructor Create(const SHA1Thumbprint:string);
    destructor Destroy;override;
  end;
  TRemoteTLSConnection=class
  private
    FSocket:TSocket;
    FContext:TRemoteSecHandle;
    FContextReady,FOpen:Boolean;
    FCipher,FPlain:TBytes;
    FHeader,FTrailer,FMaximum:Cardinal;
    FDeadline:UInt64;
    function ReadCipher:Boolean;
    function WriteSocket(Data:Pointer;Count:Integer):Boolean;
  public
    constructor Create(Socket:TSocket;Credentials:TRemoteTLSCredentials;DeadlineMS:Cardinal=5000);
    destructor Destroy;override;
    function Receive(Buffer:Pointer;Count:Integer):Integer;
    function Send(Buffer:Pointer;Count:Integer):Integer;
  end;

implementation

uses IPTVSecrets, System.Math;

type
  PSecHandle=^TRemoteSecHandle;
  TRemoteSecBuffer=record cbBuffer,BufferType:Cardinal;pvBuffer:Pointer;end;
  PRemoteSecBuffer=^TRemoteSecBuffer;
  PRemoteSecBufferDesc=^TRemoteSecBufferDesc;
  TRemoteSecBufferDesc=record Version,Count:Cardinal;Buffers:PRemoteSecBuffer;end;
  TRemoteStreamSizes=record Header,Trailer,Maximum,Buffers,BlockSize:Cardinal;end;
  TRemoteSchannelCred=record
    Version,Count:Cardinal;
    Certificates,RootStore:Pointer;
    MapperCount:Cardinal;Mappers:Pointer;
    AlgorithmCount:Cardinal;Algorithms:Pointer;
    Protocols,MinCipher,MaxCipher,SessionLife,Flags,CredFormat:Cardinal;
  end;
  TRemoteBlob=record Size:Cardinal;Data:PByte;end;
  PRemoteCertContext=^TRemoteCertContext;
  TRemoteCertContext=record
    Encoding:Cardinal;Encoded:PByte;EncodedSize:Cardinal;Info:Pointer;Store:Pointer;
  end;

function AcquireCredentialsHandleW(Principal,PackageName:PWideChar;Use:Cardinal;
  Logon,Auth,GetKey,GetKeyArg:Pointer;out Handle:TRemoteSecHandle;Expiry:Pointer):LongInt;stdcall;external 'secur32.dll';
function AcceptSecurityContext(Credentials:PSecHandle;Context:PSecHandle;
  Input:PRemoteSecBufferDesc;Requirements,Representation:Cardinal;
  out NewContext:TRemoteSecHandle;Output:PRemoteSecBufferDesc;
  out Attributes:Cardinal;Expiry:Pointer):LongInt;stdcall;external 'secur32.dll';
function DeleteSecurityContext(var Context:TRemoteSecHandle):LongInt;stdcall;external 'secur32.dll';
function FreeCredentialsHandle(var Handle:TRemoteSecHandle):LongInt;stdcall;external 'secur32.dll';
function FreeContextBuffer(Buffer:Pointer):LongInt;stdcall;external 'secur32.dll';
function QueryContextAttributesW(var Context:TRemoteSecHandle;Attribute:Cardinal;Buffer:Pointer):LongInt;stdcall;external 'secur32.dll';
function EncryptMessage(var Context:TRemoteSecHandle;Quality:Cardinal;Message:PRemoteSecBufferDesc;Sequence:Cardinal):LongInt;stdcall;external 'secur32.dll';
function DecryptMessage(var Context:TRemoteSecHandle;Message:PRemoteSecBufferDesc;Sequence:Cardinal;Quality:Pointer):LongInt;stdcall;external 'secur32.dll';
function CertOpenSystemStoreW(Provider:NativeUInt;Name:PWideChar):Pointer;stdcall;external 'crypt32.dll';
function CertFindCertificateInStore(Store:Pointer;Encoding,Flags,Kind:Cardinal;Parameters,Previous:Pointer):Pointer;stdcall;external 'crypt32.dll';
function CertCloseStore(Store:Pointer;Flags:Cardinal):BOOL;stdcall;external 'crypt32.dll';
function CertFreeCertificateContext(Context:Pointer):BOOL;stdcall;external 'crypt32.dll';
function CertVerifyTimeValidity(Time:Pointer;Info:Pointer):LongInt;stdcall;external 'crypt32.dll';

const
  SEC_E_OK=0;
  SEC_I_CONTINUE_NEEDED=$00090312;
  SEC_E_INCOMPLETE_MESSAGE=LongInt($80090318);
  SEC_I_CONTEXT_EXPIRED=$00090317;
  SECBUFFER_EMPTY=0;SECBUFFER_DATA=1;SECBUFFER_TOKEN=2;SECBUFFER_EXTRA=5;
  SECBUFFER_STREAM_TRAILER=6;SECBUFFER_STREAM_HEADER=7;
  SECBUFFER_ALERT=17;
  ASC_RET_CONFIDENTIALITY=$00000010;ASC_RET_STREAM=$00010000;
  MaxCipherBytes=131072;

constructor TRemoteTLSCredentials.Create(const SHA1Thumbprint:string);
var Digest:array[0..19] of Byte;Blob:TRemoteBlob;Store:Pointer;Cred:TRemoteSchannelCred;
begin
  inherited Create;
  var Hex:=SHA1Thumbprint.Replace(' ','');
  if Length(Hex)<>40 then raise EArgumentException.Create('Choose a current-user TLS certificate by its 40-digit thumbprint.');
  for var I:=0 to High(Digest) do
  begin
    var Part:=Copy(Hex,I*2+1,2);
    for var C in Part do if not CharInSet(C,['0'..'9','a'..'f','A'..'F']) then
      raise EArgumentException.Create('Invalid TLS certificate thumbprint.');
    Digest[I]:=StrToInt('$'+Part);
  end;
  Store:=CertOpenSystemStoreW(0,'MY');
  if Store=nil then raise Exception.Create('The current-user certificate store is unavailable.');
  try
    Blob.Size:=SizeOf(Digest);Blob.Data:=@Digest[0];
    FCertificate:=CertFindCertificateInStore(Store,$10001,0,$10000,@Blob,nil);
  finally CertCloseStore(Store,0);end;
  if FCertificate=nil then raise Exception.Create('The selected TLS certificate is not installed for this Windows user.');
  if CertVerifyTimeValidity(nil,PRemoteCertContext(FCertificate).Info)<>0 then
    raise Exception.Create('The selected TLS certificate is not currently valid.');
  Cred:=Default(TRemoteSchannelCred);Cred.Version:=4;Cred.Count:=1;
  Cred.Certificates:=@FCertificate;
  Cred.Protocols:=$00000400; // TLS 1.2 server; no obsolete SSL/TLS fallback.
  Cred.MinCipher:=128;Cred.Flags:=$10 {SCH_CRED_NO_DEFAULT_CREDS};
  if AcquireCredentialsHandleW(nil,'Microsoft Unified Security Protocol Provider',1,
    nil,@Cred,nil,nil,FHandle,nil)<>SEC_E_OK then
    raise Exception.Create('TLS credentials could not be acquired. Check the certificate private key and TLS 1.2 availability.');
  FReady:=True;
end;

destructor TRemoteTLSCredentials.Destroy;
begin
  if FReady then FreeCredentialsHandle(FHandle);
  if FCertificate<>nil then CertFreeCertificateContext(FCertificate);
  inherited;
end;

function TRemoteTLSConnection.WriteSocket(Data:Pointer;Count:Integer):Boolean;
begin
  Result:=False;var Sent:=0;
  while Sent<Count do
  begin
    if GetTickCount64>FDeadline then Exit;
    var N:=Winapi.WinSock2.send(FSocket,(PByte(Data)+Sent)^,Count-Sent,0);
    if N<=0 then Exit;Inc(Sent,N);
  end;
  Result:=True;
end;

function TRemoteTLSConnection.ReadCipher:Boolean;
var Buffer:array[0..16383] of Byte;
begin
  Result:=False;
  while GetTickCount64<=FDeadline do
  begin
    var N:=Winapi.WinSock2.recv(FSocket,Buffer,SizeOf(Buffer),0);
    if N=SOCKET_ERROR then
    begin
      var Code:=WSAGetLastError;
      if (Code=WSAETIMEDOUT) or (Code=WSAEWOULDBLOCK) then Continue;
      Exit;
    end;
    if (N<=0) or (Length(FCipher)>MaxCipherBytes-N) then Exit;
    var Old:=Length(FCipher);SetLength(FCipher,Old+N);Move(Buffer[0],FCipher[Old],N);
    Exit(True);
  end;
end;

constructor TRemoteTLSConnection.Create(Socket:TSocket;Credentials:TRemoteTLSCredentials;DeadlineMS:Cardinal);
var InputBuffers,OutputBuffers:array[0..1] of TRemoteSecBuffer;
    Input,Output:TRemoteSecBufferDesc;Attributes:Cardinal;Status:LongInt;
    Existing:PSecHandle;Sizes:TRemoteStreamSizes;
begin
  inherited Create;FSocket:=Socket;
  if (Credentials=nil) or not Credentials.FReady then raise EArgumentNilException.Create('TLS credentials');
  FDeadline:=GetTickCount64+EnsureRange(DeadlineMS,Cardinal(100),Cardinal(10000));
  if not ReadCipher then raise Exception.Create('TLS handshake did not arrive.');
  repeat
    ZeroMemory(@InputBuffers,SizeOf(InputBuffers));ZeroMemory(@OutputBuffers,SizeOf(OutputBuffers));
    InputBuffers[0].BufferType:=SECBUFFER_TOKEN;InputBuffers[0].cbBuffer:=Length(FCipher);
    InputBuffers[0].pvBuffer:=@FCipher[0];
    Input.Version:=0;Input.Count:=2;Input.Buffers:=@InputBuffers[0];
    OutputBuffers[0].BufferType:=SECBUFFER_TOKEN;
    OutputBuffers[1].BufferType:=SECBUFFER_ALERT;
    Output.Version:=0;Output.Count:=2;Output.Buffers:=@OutputBuffers[0];
    Existing:=nil;if FContextReady then Existing:=@FContext;
    Status:=AcceptSecurityContext(@Credentials.FHandle,Existing,@Input,
      $00000100 or $00010000 or $00000004 or $00000008 or $00000010 or $00008000,
      0,FContext,@Output,Attributes,nil);
    if (Status=SEC_E_OK) or (Status=SEC_I_CONTINUE_NEEDED) then FContextReady:=True;
    try
      for var Part in OutputBuffers do
        if (Part.BufferType=SECBUFFER_TOKEN) and (Part.pvBuffer<>nil) and (Part.cbBuffer>0) then
          if (Part.cbBuffer>MaxCipherBytes) or not WriteSocket(Part.pvBuffer,Part.cbBuffer) then
            raise Exception.Create('TLS handshake response failed.');
    finally
      for var Part in OutputBuffers do if Part.pvBuffer<>nil then FreeContextBuffer(Part.pvBuffer);
    end;
    if Status=SEC_E_INCOMPLETE_MESSAGE then
    begin if not ReadCipher then raise Exception.Create('Incomplete TLS handshake.');Continue;end;
    if (Status<>SEC_E_OK) and (Status<>SEC_I_CONTINUE_NEEDED) then
      raise Exception.Create('TLS negotiation failed.');
    var Extra:=InputBuffers[1].cbBuffer;
    if (InputBuffers[1].BufferType=SECBUFFER_EXTRA) and (Extra<=Cardinal(Length(FCipher))) then
      FCipher:=Copy(FCipher,Length(FCipher)-Integer(Extra),Extra)
    else FCipher:=nil;
    if Status=SEC_E_OK then Break;
    if (Length(FCipher)=0) and not ReadCipher then raise Exception.Create('TLS handshake timed out.');
  until False;
  if (Attributes and (ASC_RET_CONFIDENTIALITY or ASC_RET_STREAM))<>
    (ASC_RET_CONFIDENTIALITY or ASC_RET_STREAM) then
    raise Exception.Create('TLS did not establish the required encrypted stream.');
  if QueryContextAttributesW(FContext,4 {@SECPKG_ATTR_STREAM_SIZES},@Sizes)<>SEC_E_OK then
    raise Exception.Create('TLS stream limits are unavailable.');
  if (Sizes.Maximum=0) or (Sizes.Maximum>65536) or (Sizes.Header>4096) or (Sizes.Trailer>4096) then
    raise Exception.Create('TLS stream limits are invalid.');
  FHeader:=Sizes.Header;FTrailer:=Sizes.Trailer;FMaximum:=Sizes.Maximum;FOpen:=True;
end;

destructor TRemoteTLSConnection.Destroy;
begin
  FOpen:=False;
  if FContextReady then DeleteSecurityContext(FContext);
  if Length(FPlain)>0 then SecureZeroMemory(@FPlain[0],Length(FPlain));
  inherited;
end;

function TRemoteTLSConnection.Receive(Buffer:Pointer;Count:Integer):Integer;
var Parts:array[0..3] of TRemoteSecBuffer;Desc:TRemoteSecBufferDesc;Status:LongInt;
begin
  Result:=-1;if not FOpen or (Buffer=nil) or (Count<=0) then Exit;
  FDeadline:=GetTickCount64+2000;
  while Length(FPlain)=0 do
  begin
    if (Length(FCipher)=0) and not ReadCipher then Exit;
    ZeroMemory(@Parts,SizeOf(Parts));Parts[0].BufferType:=SECBUFFER_DATA;
    Parts[0].cbBuffer:=Length(FCipher);Parts[0].pvBuffer:=@FCipher[0];
    Desc.Version:=0;Desc.Count:=4;Desc.Buffers:=@Parts[0];
    Status:=DecryptMessage(FContext,@Desc,0,nil);
    if Status=SEC_E_INCOMPLETE_MESSAGE then begin if not ReadCipher then Exit;Continue;end;
    if Status=SEC_I_CONTEXT_EXPIRED then begin FOpen:=False;Exit(0);end;
    // No renegotiation or client authentication is offered on this bounded,
    // single-request HTTP connection. Reconnect using the normal handshake.
    if Status<>SEC_E_OK then begin FOpen:=False;Exit;end;
    var Extra:Cardinal:=0;
    for var Part in Parts do
    begin
      if Part.BufferType=SECBUFFER_DATA then
      begin
        if (Part.cbBuffer>FMaximum) or ((Part.cbBuffer>0) and (Part.pvBuffer=nil)) then Exit;
        SetLength(FPlain,Part.cbBuffer);
        if Part.cbBuffer>0 then Move(Part.pvBuffer^,FPlain[0],Part.cbBuffer);
      end
      else if Part.BufferType=SECBUFFER_EXTRA then Extra:=Part.cbBuffer;
    end;
    if Extra>Cardinal(Length(FCipher)) then Exit;
    if Extra>0 then FCipher:=Copy(FCipher,Length(FCipher)-Integer(Extra),Extra) else FCipher:=nil;
    if GetTickCount64>FDeadline then Exit;
  end;
  Result:=Min(Count,Length(FPlain));Move(FPlain[0],Buffer^,Result);
  FPlain:=Copy(FPlain,Result,Length(FPlain)-Result);
end;

function TRemoteTLSConnection.Send(Buffer:Pointer;Count:Integer):Integer;
var Parts:array[0..3] of TRemoteSecBuffer;Desc:TRemoteSecBufferDesc;Data:TBytes;
begin
  Result:=-1;if not FOpen or (Buffer=nil) or (Count<=0) then Exit;
  var N:=Min(Cardinal(Count),FMaximum);
  SetLength(Data,FHeader+N+FTrailer);Move(Buffer^,Data[FHeader],N);
  ZeroMemory(@Parts,SizeOf(Parts));
  Parts[0].BufferType:=SECBUFFER_STREAM_HEADER;Parts[0].cbBuffer:=FHeader;Parts[0].pvBuffer:=@Data[0];
  Parts[1].BufferType:=SECBUFFER_DATA;Parts[1].cbBuffer:=N;Parts[1].pvBuffer:=@Data[FHeader];
  Parts[2].BufferType:=SECBUFFER_STREAM_TRAILER;Parts[2].cbBuffer:=FTrailer;Parts[2].pvBuffer:=@Data[FHeader+N];
  Desc.Version:=0;Desc.Count:=4;Desc.Buffers:=@Parts[0];
  if EncryptMessage(FContext,0,@Desc,0)<>SEC_E_OK then Exit;
  FDeadline:=GetTickCount64+2000;
  for var I:=0 to 2 do
    if (Parts[I].cbBuffer>0) and not WriteSocket(Parts[I].pvBuffer,Parts[I].cbBuffer) then Exit;
  Result:=N;
end;

end.
