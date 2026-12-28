unit IPTVSecrets;

interface

uses System.SysUtils;

// Credentials are bound to the current Windows user by DPAPI. Never silently
// return an encrypted value as a usable password when decryption fails.
function IsProtectedIPTVSecret(const Value: string): Boolean;
function ProtectIPTVSecret(const Value: string): string;
function UnprotectIPTVSecret(const Value: string): string;
// Windows can lose the key of everything sealed before (account repair, a reset
// password, a copied profile). A state file sealed with it can never be read
// again and must not block the player: it is renamed to "<name>.locked" and True
// is returned. A damaged file is left alone.
function SetAsideLockedFile(const Path: string): Boolean;

procedure SecureZeroMemory(Buffer: Pointer; Count: NativeUInt);

implementation

uses Winapi.Windows, System.IOUtils, System.NetEncoding, System.Hash, System.Generics.Collections;

{$O-}
procedure SecureZeroMemory(Buffer: Pointer; Count: NativeUInt);
var Cursor: PByte;
begin
  Cursor := Buffer;
  while Count > 0 do
  begin
    Cursor^ := 0;
    Inc(Cursor);
    Dec(Count);
  end;
end;
{$O+}

const SecretPrefix = 'dpapi-v2:'; MaxSecretBytes = 64 * 1024;

var Made: TDictionary<string,string>;

type
  TCryptBlob = record
    Size: DWORD;
    Data: PByte;
  end;

function CryptProtectData(var Input: TCryptBlob; Description: PWideChar;
  Entropy, Reserved, Prompt: Pointer; Flags: DWORD; var Output: TCryptBlob): BOOL;
  stdcall; external 'crypt32.dll';
function CryptUnprotectData(var Input: TCryptBlob; Description, Entropy,
  Reserved, Prompt: Pointer; Flags: DWORD; var Output: TCryptBlob): BOOL;
  stdcall; external 'crypt32.dll';

function Transform(const Value: TBytes; Protect: Boolean): TBytes;
var Input, Output: TCryptBlob; OK: BOOL;
begin
  Result := nil;
  if (Length(Value)=0) or (Length(Value)>MaxSecretBytes) then
    raise EArgumentException.Create('Invalid protected setting size');
  Input.Size := Length(Value); Input.Data := @Value[0];
  Output := Default(TCryptBlob);
  if Protect then OK := CryptProtectData(Input,nil,nil,nil,nil,1,Output)
  else OK := CryptUnprotectData(Input,nil,nil,nil,nil,1,Output);
  if not OK then raise EConvertError.Create('The protected IPTV setting is unavailable for this Windows account');
  try
    if (Output.Size=0) or (Output.Size>MaxSecretBytes) then
      raise EConvertError.Create('Invalid protected setting');
    SetLength(Result,Output.Size);
    Move(Output.Data^,Result[0],Output.Size);
  finally
    if Output.Data<>nil then
    begin
      SecureZeroMemory(Output.Data,Output.Size);
      LocalFree(HLOCAL(Output.Data));
    end;
  end;
end;

function IsProtectedIPTVSecret(const Value:string):Boolean;
begin Result := Value.StartsWith(SecretPrefix); end;

function ProtectIPTVSecret(const Value:string):string;
begin
  if Value='' then Exit('');
  if IsProtectedIPTVSecret(Value) then
  begin
    // Restore/import may supply an already protected value: validate it first.
    UnprotectIPTVSecret(Value);
    Exit(Value);
  end;
  // Windows may take tens of milliseconds for each call: what was protected in
  // this run is reused. Only the protected text and a hash are remembered.
  var Mark := THashSHA2.GetHashString(Value);
  TMonitor.Enter(Made);
  try if Made.TryGetValue(Mark,Result) then Exit; finally TMonitor.Exit(Made); end;
  var Bytes := TEncoding.UTF8.GetBytes(Value);
  try Result := SecretPrefix+TNetEncoding.Base64.EncodeBytesToString(Transform(Bytes,True));
  finally if Length(Bytes)>0 then SecureZeroMemory(@Bytes[0],Length(Bytes)); end;
  TMonitor.Enter(Made);
  try
    if Made.Count>=64 then Made.Clear;
    Made.AddOrSetValue(Mark,Result);
  finally TMonitor.Exit(Made); end;
end;

function UnprotectIPTVSecret(const Value:string):string;
begin
  if not IsProtectedIPTVSecret(Value) then Exit(Value);
  if Length(Value)>MaxSecretBytes*2 then raise EConvertError.Create('Protected setting exceeds size limit');
  var Bytes := TNetEncoding.Base64.DecodeStringToBytes(Copy(Value,Length(SecretPrefix)+1,MaxInt));
  var Clear := Transform(Bytes,False);
  try Result := TEncoding.UTF8.GetString(Clear);
  finally if Length(Clear)>0 then SecureZeroMemory(@Clear[0],Length(Clear)); end;
end;

function SetAsideLockedFile(const Path: string): Boolean;
const BadKeyState = DWORD($8009000B);
var Input, Output: TCryptBlob;
begin
  Result := False;
  try
    if not TFile.Exists(Path) or (TFile.GetSize(Path) > 64 * 1024 * 1024) then Exit;
    var Bytes := TFile.ReadAllBytes(Path);
    var Mark := TEncoding.ANSI.GetBytes(SecretPrefix);
    var Start := 0;
    if (Length(Bytes) > 3) and (Bytes[0] = $EF) and (Bytes[1] = $BB) and (Bytes[2] = $BF) then Start := 3;
    if (Length(Bytes) > Start + Length(Mark)) and CompareMem(@Bytes[Start], @Mark[0], Length(Mark)) then
      Bytes := TNetEncoding.Base64.DecodeStringToBytes(Trim(TEncoding.ANSI.GetString(Bytes, Start + Length(Mark),
        Length(Bytes) - Start - Length(Mark))));
    if Length(Bytes) = 0 then Exit;
    Input.Size := Length(Bytes); Input.Data := @Bytes[0];
    Output := Default(TCryptBlob);
    if CryptUnprotectData(Input,nil,nil,nil,nil,1,Output) then
    begin
      SecureZeroMemory(Output.Data,Output.Size);
      LocalFree(HLOCAL(Output.Data));
      Exit;
    end;
    if GetLastError <> BadKeyState then Exit;
    Result := MoveFileEx(PChar(Path),PChar(Path+'.locked'),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
  except Result := False; end;
end;

initialization
  Made := TDictionary<string,string>.Create;
finalization
  FreeAndNil(Made);
end.
