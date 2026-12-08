program HandleCycleProbe;
{ Repeats LibVLC player create/play/stop/release cycles in one process and prints the process handle count
  after each cycle, to separate engine-side handle growth from application-side growth.
  Usage: HandleCycleProbe <libvlc dir> <media URL or URL prefix ending in /> [cycles] [seconds per cycle] [vout] [extra libvlc args...]
  Uses a hidden top-level window as the video HWND (same D3D11 output path as the app); never shown. }
{$APPTYPE CONSOLE}
uses Winapi.Windows, Winapi.Messages, System.SysUtils, System.StrUtils, System.Math, LibVLC;

function GetProcessHandleCount(h: THandle; var c: DWORD): BOOL; stdcall; external kernel32;

procedure Pump(ms: Cardinal);
var M: TMsg; T: UInt64;
begin
  T := GetTickCount64 + ms;
  while GetTickCount64 < T do
  begin
    while PeekMessage(M, 0, 0, 0, PM_REMOVE) do begin TranslateMessage(M); DispatchMessage(M); end;
    Sleep(10);
  end;
end;

var A: array of AnsiString; Args: array of PAnsiChar; Inst: Plibvlc_instance_t; M: Plibvlc_media_t;
    P: Plibvlc_media_player_t; Wnd: HWND; I, N, Secs: Integer; C: DWORD; S: string;
begin
  if not LoadLibVLC(ParamStr(1)) then begin Writeln('load failed: ', LibVLCLoadError); Halt(2); end;
  N := StrToIntDef(ParamStr(3), 20); Secs := StrToIntDef(ParamStr(4), 3);
  A := ['--quiet', '--ignore-config', '--no-video-title-show', '--aout=adummy', AnsiString('--vout=' + (ParamStr(5) + 'direct3d11').Substring(0, IfThen(ParamStr(5) = '', 10, Length(ParamStr(5)))))];
  for I := 6 to ParamCount do A := A + [AnsiString(ParamStr(I))];
  SetLength(Args, Length(A)); for I := 0 to High(A) do Args[I] := PAnsiChar(A[I]);
  Inst := libvlc_new(Length(Args), @Args[0]);
  Wnd := CreateWindowEx(WS_EX_TOOLWINDOW, 'STATIC', 'probe', WS_POPUP, 0, 0, 320, 180, 0, 0, HInstance, nil);
  GetProcessHandleCount(GetCurrentProcess, C); S := Format('{"version":"%s","start":%d,"after_cycle":[', [LibVLCLoadedVersion, C]);
  for I := 1 to N do
  begin
    M := libvlc_media_new_location(Inst, PAnsiChar(UTF8String(IfThen(ParamStr(2).EndsWith('/'), ParamStr(2) + IntToStr(I) + '.ts', ParamStr(2)))));
    libvlc_media_add_option(M, ':network-caching=1000');
    P := libvlc_media_player_new_from_media(M);
    libvlc_media_player_set_hwnd(P, Pointer(Wnd));
    libvlc_media_player_play(P); Pump(Secs * 1000);
    libvlc_media_player_stop(P); libvlc_media_player_release(P); libvlc_media_release(M); Pump(300);
    GetProcessHandleCount(GetCurrentProcess, C);
    if I > 1 then S := S + ','; S := S + IntToStr(C);
  end;
  libvlc_release(Inst); Pump(500); GetProcessHandleCount(GetCurrentProcess, C);
  Writeln(S + Format('],"after_release":%d}', [C]));
  DestroyWindow(Wnd);
end.
