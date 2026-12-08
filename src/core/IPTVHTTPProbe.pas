unit IPTVHTTPProbe;

interface

uses System.SysUtils;

// Worker-only bounded prefix request. Reads HTTP status BEFORE any body bytes,
// closes even an infinite 200 response after at most MaximumBytes, follows no
// redirects, uses no ambient cookies/auth, and preserves certificate validation.
function ReadIPTVHTTPPrefix(const URL:string;const Options:TArray<string>;
  MaximumBytes:Integer;out Status:Integer;const Cancel:TFunc<Boolean> = nil):TBytes;

implementation

uses Winapi.Windows, System.Net.URLClient, System.StrUtils, System.RegularExpressions;

type
  TWHOpen=function(Agent:PWideChar;Access:DWORD;Proxy,Bypass:PWideChar;Flags:DWORD):Pointer;stdcall;
  TWHConnect=function(Session:Pointer;Server:PWideChar;Port:Word;Reserved:DWORD):Pointer;stdcall;
  TWHOpenRequest=function(Connection:Pointer;Verb,ObjectName,Version,Referrer:PWideChar;
    AcceptTypes:Pointer;Flags:DWORD):Pointer;stdcall;
  TWHSetOption=function(Handle:Pointer;Option:DWORD;Buffer:Pointer;Length:DWORD):BOOL;stdcall;
  TWHSetTimeouts=function(Handle:Pointer;Resolve,Connect,Send,Receive:Integer):BOOL;stdcall;
  TWHSent=function(Request:Pointer;Headers:PWideChar;HeaderLength:DWORD;Optional:Pointer;
    OptionalLength,TotalLength:DWORD;Context:NativeUInt):BOOL;stdcall;
  TWHReceive=function(Request,Reserved:Pointer):BOOL;stdcall;
  TWHHeaders=function(Request:Pointer;InfoLevel:DWORD;Name:PWideChar;Buffer:Pointer;
    var Length:DWORD;Index:Pointer):BOOL;stdcall;
  TWHRead=function(Request,Buffer:Pointer;Requested:DWORD;out ReadCount:DWORD):BOOL;stdcall;
  TWHClose=function(Handle:Pointer):BOOL;stdcall;

function ReadIPTVHTTPPrefix(const URL:string;const Options:TArray<string>;
  MaximumBytes:Integer;out Status:Integer;const Cancel:TFunc<Boolean>):TBytes;
var Module:HMODULE;Session,Connection,Request:Pointer;Deadline:UInt64;
  Open:TWHOpen;Connect:TWHConnect;OpenRequest:TWHOpenRequest;SetOption:TWHSetOption;
  SetTimeouts:TWHSetTimeouts;Send:TWHSent;Receive:TWHReceive;QueryHeaders:TWHHeaders;Read:TWHRead;Close:TWHClose;
  procedure Check;
  begin
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('Archive probe cancelled.');
    if GetTickCount64>=Deadline then raise EAbort.Create('Archive probe deadline exceeded.');
  end;
  procedure Bind(var Address;const Name:AnsiString);
  begin
    PPointer(@Address)^:=GetProcAddress(Module,PAnsiChar(Name));
    if PPointer(@Address)^=nil then raise EInvalidOpException.Create('Windows HTTP is unavailable.');
  end;
begin
  Result:=nil;Status:=0;Module:=0;Session:=nil;Connection:=nil;Request:=nil;Close:=nil;
  if (MaximumBytes<1) or (MaximumBytes>64*1024) or (Length(URL)>16384) or
    TRegEx.IsMatch(URL,'[\x00-\x20\x7f]') or (Length(Options)>16) then
    raise EArgumentException.Create('Invalid HTTP probe limits.');
  var URI:=TURI.Create(URL);
  if not (SameText(URI.Scheme,'http') or SameText(URI.Scheme,'https')) or
    (URI.Host='') or (URI.UserName<>'') or (URI.Password<>'') or (URI.Fragment<>'') then
    raise EArgumentException.Create('Invalid HTTP probe URL.');
  var Agent:='VLCModern/ArchiveProbe';var Referrer:='';
  for var Option in Options do
  begin
    if (Length(Option)>2080) or TRegEx.IsMatch(Option,'[\x00-\x1f\x7f]') then
      raise EArgumentException.Create('Invalid HTTP probe identity.');
    if StartsText(':http-user-agent=',Option) then Agent:=Copy(Option,18,MaxInt)
    else if StartsText(':http-referrer=',Option) then Referrer:=Copy(Option,16,MaxInt);
  end;
  Deadline:=GetTickCount64+12000;
  try
    var SystemPath:array[0..MAX_PATH] of Char;
    var N:=GetSystemDirectory(@SystemPath[0],Length(SystemPath));
    if (N=0) or (N>=DWORD(Length(SystemPath))) then raise EInvalidOpException.Create('Windows directory unavailable.');
    Module:=LoadLibrary(PChar(IncludeTrailingPathDelimiter(string(PChar(@SystemPath[0])))+'winhttp.dll'));
    if Module=0 then raise EInvalidOpException.Create('Windows HTTP is unavailable.');
    Bind(Open,'WinHttpOpen');Bind(Connect,'WinHttpConnect');Bind(OpenRequest,'WinHttpOpenRequest');
    Bind(SetOption,'WinHttpSetOption');Bind(SetTimeouts,'WinHttpSetTimeouts');Bind(Send,'WinHttpSendRequest');
    Bind(Receive,'WinHttpReceiveResponse');Bind(QueryHeaders,'WinHttpQueryHeaders');Bind(Read,'WinHttpReadData');
    Bind(Close,'WinHttpCloseHandle');
    Check;Session:=Open(PWideChar(Agent),0,nil,nil,0);
    if Session=nil then RaiseLastOSError;
    if not SetTimeouts(Session,1500,2000,2000,2000) then RaiseLastOSError;
    // TLS 1.2 is available on updated Windows 7 SP1; no SSL downgrade or
    // certificate-ignore option is ever enabled. Newer Windows also supports it.
    var Protocol:DWORD:=$00000800;
    if SameText(URI.Scheme,'https') and not SetOption(Session,84,@Protocol,SizeOf(Protocol)) then RaiseLastOSError;
    Check;var Port:=URI.Port;if Port<=0 then if SameText(URI.Scheme,'https') then Port:=443 else Port:=80;
    if Port>65535 then raise EArgumentException.Create('Invalid HTTP probe port.');
    Connection:=Connect(Session,PWideChar(URI.Host),Word(Port),0);if Connection=nil then RaiseLastOSError;
    var Path:=URI.Path;if Path='' then Path:='/';if URI.Query<>'' then Path:=Path+'?'+URI.Query;
    var Flags:DWORD:=0;if SameText(URI.Scheme,'https') then Flags:=$00800000;
    Request:=OpenRequest(Connection,'GET',PWideChar(Path),nil,nil,nil,Flags);
    if Request=nil then RaiseLastOSError;
    var Disabled:DWORD:=1 or 2 or 4; // cookies, redirects and automatic authentication.
    if not SetOption(Request,63,@Disabled,SizeOf(Disabled)) then RaiseLastOSError;
    var Headers:='Accept-Encoding: identity'#13#10+'Range: bytes=0-'+IntToStr(MaximumBytes-1)+#13#10;
    if Referrer<>'' then Headers:=Headers+'Referer: '+Referrer+#13#10;
    Check;if not Send(Request,PWideChar(Headers),Length(Headers),nil,0,0,0) then RaiseLastOSError;
    Check;if not Receive(Request,nil) then RaiseLastOSError;
    var Code:DWORD:=0;var Size:DWORD:=SizeOf(Code);
    if not QueryHeaders(Request,19 or $20000000,nil,@Code,Size,nil) then RaiseLastOSError;
    Status:=Code;
    if not (Status in [200,206]) then Exit;
    SetLength(Result,MaximumBytes);var Count:=0;
    while Count<MaximumBytes do
    begin
      Check;var Received:DWORD:=0;
      if not Read(Request,@Result[Count],MaximumBytes-Count,Received) then RaiseLastOSError;
      if Received=0 then Break;
      Inc(Count,Received);
    end;
    SetLength(Result,Count);
  finally
    if Assigned(Close) then
    begin
      if Request<>nil then Close(Request);if Connection<>nil then Close(Connection);if Session<>nil then Close(Session);
    end;
    if Module<>0 then FreeLibrary(Module);
  end;
end;

end.
