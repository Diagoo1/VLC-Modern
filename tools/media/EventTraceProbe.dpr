program EventTraceProbe;
{ Attributes leaked Win32 Event handles to the calling module during LibVLC play cycles.
  IAT-hooks CreateEventA/W, CreateEventExA/W and CloseHandle in every loaded module (re-scanned each cycle),
  records the caller module of each event and prints events still open after the cycles, grouped by module.
  Usage: EventTraceProbe <libvlc dir> <media URL> [cycles] [seconds] [extra libvlc args...]   (diagnostic only) }
{$APPTYPE CONSOLE}
uses Winapi.Windows, Winapi.Messages, Winapi.PsAPI, System.SysUtils, System.Generics.Collections, LibVLC;

type
  TCreateEventW = function(a: PSecurityAttributes; m, i: BOOL; n: PWideChar): THandle; stdcall;
  TCreateEventA = function(a: PSecurityAttributes; m, i: BOOL; n: PAnsiChar): THandle; stdcall;
  TCreateEventExW = function(a: PSecurityAttributes; n: PWideChar; f, acc: DWORD): THandle; stdcall;
  TCreateEventExA = function(a: PSecurityAttributes; n: PAnsiChar; f, acc: DWORD): THandle; stdcall;
  TCloseHandle = function(h: THandle): BOOL; stdcall;
  TD3D11CreateDevice = function(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10: Pointer): HRESULT; stdcall;
function GetModuleHandleExW(Flags: DWORD; Addr: Pointer; var M: HMODULE): BOOL; stdcall; external kernel32;
const GMH_FROM_ADDRESS = 4; GMH_UNCHANGED = 2;
var
  RealW: TCreateEventW; RealA: TCreateEventA; RealExW: TCreateEventExW; RealExA: TCreateEventExA; RealClose: TCloseHandle;
  Live: TDictionary<THandle, string>; Lock: TRTLCriticalSection; Tracking: Boolean;
  RealD3D: TD3D11CreateDevice; D3DCallers: TDictionary<string, Integer>;

function CallerModule(Addr: Pointer): string;
var H: HMODULE; B: array[0..MAX_PATH] of Char;
begin
  Result := '?';
  if GetModuleHandleExW(GMH_FROM_ADDRESS or GMH_UNCHANGED, Addr, H) and
     (GetModuleFileName(H, B, MAX_PATH) > 0) then Result := ExtractFileName(B);
end;
procedure Note(H: THandle; Ret: Pointer);
begin
  if (H = 0) or not Tracking then Exit;
  EnterCriticalSection(Lock); try Live.AddOrSetValue(H, CallerModule(Ret)); finally LeaveCriticalSection(Lock); end;
end;
function HookW(a: PSecurityAttributes; m, i: BOOL; n: PWideChar): THandle; stdcall;
begin Result := RealW(a, m, i, n); Note(Result, ReturnAddress); end;
function HookA(a: PSecurityAttributes; m, i: BOOL; n: PAnsiChar): THandle; stdcall;
begin Result := RealA(a, m, i, n); Note(Result, ReturnAddress); end;
function HookExW(a: PSecurityAttributes; n: PWideChar; f, acc: DWORD): THandle; stdcall;
begin Result := RealExW(a, n, f, acc); Note(Result, ReturnAddress); end;
function HookExA(a: PSecurityAttributes; n: PAnsiChar; f, acc: DWORD): THandle; stdcall;
begin Result := RealExA(a, n, f, acc); Note(Result, ReturnAddress); end;
function HookD3D(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10: Pointer): HRESULT; stdcall;
var M: string; C: Integer;
begin
  Result := RealD3D(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10);
  if not Tracking then Exit;
  M := CallerModule(ReturnAddress);
  EnterCriticalSection(Lock); try C := 0; D3DCallers.TryGetValue(M, C); D3DCallers.AddOrSetValue(M, C + 1); finally LeaveCriticalSection(Lock); end;
end;
var RealGPA: function(M: HMODULE; N: PAnsiChar): Pointer; stdcall;
function HookGPA(M: HMODULE; N: PAnsiChar): Pointer; stdcall;
var S: string; C: Integer;
begin
  Result := RealGPA(M, N);
  if (NativeUInt(N) > $FFFF) and Tracking then
  begin
    S := string(AnsiString(N));
    if S.StartsWith('D3D11CreateDevice') or S.StartsWith('CreateDXGIFactory') or S.StartsWith('Direct3DCreate9') then
    begin
      S := S + '@' + CallerModule(ReturnAddress);
      EnterCriticalSection(Lock); try C := 0; D3DCallers.TryGetValue(S, C); D3DCallers.AddOrSetValue(S, C + 1); finally LeaveCriticalSection(Lock); end;
      if (S.StartsWith('D3D11CreateDevice@')) then begin @RealD3D := Result; Result := @HookD3D; end;
    end;
  end;
end;
function HookClose(h: THandle): BOOL; stdcall;
begin
  EnterCriticalSection(Lock); try Live.Remove(h); finally LeaveCriticalSection(Lock); end;
  Result := RealClose(h);
end;

procedure PatchModule(M: HMODULE; const Targets: array of Pointer; const Hooks: array of Pointer);
var Dos: PImageDosHeader; Nt: PImageNtHeaders; Dir: PImageImportDescriptor; Thunk: PImageThunkData; I: Integer; Old: DWORD;
begin
  Dos := Pointer(M); if Dos.e_magic <> IMAGE_DOS_SIGNATURE then Exit;
  Nt := Pointer(NativeUInt(M) + NativeUInt(Dos._lfanew));
  if Nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress = 0 then Exit;
  Dir := Pointer(NativeUInt(M) + Nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress);
  while Dir.Name <> 0 do
  begin
    Thunk := Pointer(NativeUInt(M) + Dir.FirstThunk);
    while Thunk._Function <> 0 do
    begin
      for I := 0 to High(Targets) do
        if (Targets[I] <> nil) and (Pointer(Thunk._Function) = Targets[I]) then
          if VirtualProtect(@Thunk._Function, SizeOf(Pointer), PAGE_READWRITE, Old) then
          begin Thunk._Function := DWORD(Hooks[I]); VirtualProtect(@Thunk._Function, SizeOf(Pointer), Old, Old); end;
      Inc(Thunk);
    end;
    Inc(Dir);
  end;
end;

procedure PatchAll;
var Mods: array[0..1023] of HMODULE; Need: DWORD; I: Integer; K32, KB: HMODULE; T, H: array of Pointer;
  procedure Add(Lib: HMODULE; const Name: string; Hook: Pointer);
  var P: Pointer; begin P := GetProcAddress(Lib, PChar(Name)); if P <> nil then begin T := T + [P]; H := H + [Hook]; end; end;
begin
  K32 := GetModuleHandle('kernel32.dll'); KB := GetModuleHandle('kernelbase.dll');
  for var Lib in [K32, KB] do
  begin
    Add(Lib, 'CreateEventW', @HookW); Add(Lib, 'CreateEventA', @HookA);
    Add(Lib, 'CreateEventExW', @HookExW); Add(Lib, 'CreateEventExA', @HookExA); Add(Lib, 'CloseHandle', @HookClose);
    Add(Lib, 'GetProcAddress', @HookGPA);
  end;
  if (@RealD3D = nil) and (GetModuleHandle('d3d11.dll') <> 0) then
    @RealD3D := GetProcAddress(GetModuleHandle('d3d11.dll'), 'D3D11CreateDevice');
  if @RealD3D <> nil then begin T := T + [@RealD3D]; H := H + [@HookD3D]; end;
  if not EnumProcessModules(GetCurrentProcess, @Mods[0], SizeOf(Mods), Need) then Exit;
  for I := 0 to Need div SizeOf(HMODULE) - 1 do
    if (Mods[I] <> HInstance) and (Mods[I] <> K32) and (Mods[I] <> KB) then PatchModule(Mods[I], T, H);
end;

function EmptyThread(P: Pointer): DWORD; stdcall; begin Result := 0; end;

procedure Pump(ms: Cardinal);
var M: TMsg; T: UInt64;
begin
  T := GetTickCount64 + ms;
  while GetTickCount64 < T do
  begin while PeekMessage(M, 0, 0, 0, PM_REMOVE) do begin TranslateMessage(M); DispatchMessage(M); end; Sleep(10); end;
end;

var A: array of AnsiString; Args: array of PAnsiChar; Inst: Plibvlc_instance_t; Med: Plibvlc_media_t;
    P: Plibvlc_media_player_t; Wnd: HWND; I, N, Secs: Integer; Counts: TDictionary<string, Integer>; S: string;
begin
  InitializeCriticalSection(Lock); Live := TDictionary<THandle, string>.Create; Counts := TDictionary<string, Integer>.Create; D3DCallers := TDictionary<string, Integer>.Create;
  @RealW := GetProcAddress(GetModuleHandle('kernel32.dll'), 'CreateEventW'); @RealA := GetProcAddress(GetModuleHandle('kernel32.dll'), 'CreateEventA');
  @RealExW := GetProcAddress(GetModuleHandle('kernel32.dll'), 'CreateEventExW'); @RealExA := GetProcAddress(GetModuleHandle('kernel32.dll'), 'CreateEventExA');
  @RealClose := GetProcAddress(GetModuleHandle('kernel32.dll'), 'CloseHandle');
  @RealGPA := GetProcAddress(GetModuleHandle('kernel32.dll'), 'GetProcAddress');
  if not LoadLibVLC(ParamStr(1)) then begin Writeln('load failed: ', LibVLCLoadError); Halt(2); end;
  N := StrToIntDef(ParamStr(3), 10); Secs := StrToIntDef(ParamStr(4), 2);
  A := ['--quiet', '--ignore-config', '--no-video-title-show', '--aout=adummy'];
  for I := 5 to ParamCount do A := A + [AnsiString(ParamStr(I))];
  SetLength(Args, Length(A)); for I := 0 to High(A) do Args[I] := PAnsiChar(A[I]);
  Inst := libvlc_new(Length(Args), @Args[0]);
  Wnd := CreateWindowEx(WS_EX_TOOLWINDOW, 'STATIC', 'probe', WS_POPUP, 0, 0, 320, 180, 0, 0, HInstance, nil);
  for I := 0 to N do
  begin
    if I = 1 then begin EnterCriticalSection(Lock); Live.Clear; LeaveCriticalSection(Lock); Tracking := True; end; // cycle 0 = warm-up
    Med := libvlc_media_new_location(Inst, PAnsiChar(UTF8String(ParamStr(2))));
    P := libvlc_media_player_new_from_media(Med);
    libvlc_media_player_set_hwnd(P, Pointer(Wnd));
    libvlc_media_player_play(P); Pump(400); PatchAll; Pump(Secs * 1000 - 400);
    libvlc_media_player_stop(P); libvlc_media_player_release(P); libvlc_media_release(Med); Pump(300);
    PatchAll;
  end;
  if GetEnvironmentVariable('ETP_THREADS') <> '' then
  begin // control: plain threads that do nothing, no LibVLC call, after the GPU driver is loaded
    EnterCriticalSection(Lock); Live.Clear; LeaveCriticalSection(Lock);
    for I := 1 to StrToIntDef(GetEnvironmentVariable('ETP_THREADS'), 20) do
    begin
      var Tid: DWORD; var TH := CreateThread(nil, 0, @EmptyThread, nil, 0, Tid);
      WaitForSingleObject(TH, INFINITE); CloseHandle(TH);
    end;
    N := -StrToIntDef(GetEnvironmentVariable('ETP_THREADS'), 20); // negative cycles = empty-thread control
  end;
  Tracking := False;
  EnterCriticalSection(Lock);
  for var Pair in Live do begin var C := 0; Counts.TryGetValue(Pair.Value, C); Counts.AddOrSetValue(Pair.Value, C + 1); end;
  LeaveCriticalSection(Lock);
  S := Format('{"version":"%s","cycles":%d,"open_events_by_caller":{', [LibVLCLoadedVersion, N]); I := 0;
  for var Pair in Counts do begin if I > 0 then S := S + ','; S := S + Format('"%s":%d', [Pair.Key, Pair.Value]); Inc(I); end;
  S := S + '},"d3d11_create_device_callers":{'; I := 0;
  for var Pair in D3DCallers do begin if I > 0 then S := S + ','; S := S + Format('"%s":%d', [Pair.Key, Pair.Value]); Inc(I); end;
  Writeln(S + '}}');
  libvlc_release(Inst); DestroyWindow(Wnd);
end.
