program FirstFrameProbe;
{ Measures video display timing through LibVLC video callbacks (no window, dummy audio).
  Usage: FirstFrameProbe <libvlc dir> <media URL/path> [network-caching ms] [seconds]
  Prints JSON: first_display_ms (after play), gaps of the first displayed frames, max gap among the first 10.
  The first-frame freeze shows as a first->second display gap close to the caching delay. }
{$APPTYPE CONSOLE}
uses Winapi.Windows, System.SysUtils, System.Math, LibVLC;

var Freq, T0: Int64; Stamps: array[0..999] of Int64; Count: Integer; Buffer: TBytes;

function NowMs: Double; var C: Int64; begin QueryPerformanceCounter(C); Result := (C - T0) * 1000.0 / Freq; end;

function FormatCb(opaque: PPointer; chroma: PAnsiChar; width, height, pitches, lines: PCardinal): Cardinal; cdecl;
begin
  Move(AnsiString('RV32')[1], chroma^, 4);
  width^ := 320; height^ := 180; pitches^ := 320 * 4; lines^ := 180;
  SetLength(Buffer, 320 * 4 * 180); Result := 1;
end;
procedure CleanupCb(opaque: Pointer); cdecl; begin end;
function LockCb(opaque: Pointer; planes: PPointer): Pointer; cdecl; begin planes^ := @Buffer[0]; Result := nil; end;
procedure UnlockCb(opaque, picture: Pointer; planes: PPointer); cdecl; begin end;
procedure DisplayCb(opaque, picture: Pointer); cdecl;
var C: Int64;
begin
  if Count <= High(Stamps) then begin QueryPerformanceCounter(C); Stamps[Count] := C; Inc(Count); end;
end;

var Args: array of PAnsiChar; A: array of AnsiString; Inst: Plibvlc_instance_t; M: Plibvlc_media_t;
    P: Plibvlc_media_player_t; Caching, Secs, I: Integer; Opt: AnsiString; S: string; MaxGap: Double;
begin
  if not LoadLibVLC(ParamStr(1)) then begin Writeln('{"error":"load ', LibVLCLoadError, '"}'); Halt(2); end;
  Caching := StrToIntDef(ParamStr(3), 1500); Secs := StrToIntDef(ParamStr(4), 6);
  A := ['--quiet', '--ignore-config', '--no-video-title-show', '--aout=adummy', '--no-osd'];
  SetLength(Args, Length(A)); for I := 0 to High(A) do Args[I] := PAnsiChar(A[I]);
  Inst := libvlc_new(Length(Args), @Args[0]);
  if Inst = nil then begin Writeln('{"error":"libvlc_new"}'); Halt(3); end;
  if Pos('://', ParamStr(2)) > 0 then M := libvlc_media_new_location(Inst, PAnsiChar(UTF8String(ParamStr(2))))
  else M := libvlc_media_new_path(Inst, PAnsiChar(UTF8String(ParamStr(2))));
  Opt := AnsiString(Format(':network-caching=%d', [Caching])); libvlc_media_add_option(M, PAnsiChar(Opt));
  Opt := AnsiString(Format(':file-caching=%d', [Caching])); libvlc_media_add_option(M, PAnsiChar(Opt));
  P := libvlc_media_player_new_from_media(M);
  libvlc_video_set_callbacks(P, @LockCb, @UnlockCb, @DisplayCb, nil);
  libvlc_video_set_format_callbacks(P, @FormatCb, @CleanupCb);
  QueryPerformanceFrequency(Freq); QueryPerformanceCounter(T0);
  libvlc_media_player_play(P);
  Sleep(Secs * 1000);
  libvlc_media_player_stop(P); libvlc_media_player_release(P); libvlc_media_release(M); libvlc_release(Inst);
  S := Format('{"version":"%s","frames":%d', [LibVLCLoadedVersion, Count]);
  if Count > 0 then S := S + Format(',"first_display_ms":%.0f', [(Stamps[0] - T0) * 1000.0 / Freq]);
  MaxGap := 0; S := S + ',"gaps_ms":[';
  for I := 1 to Min(Count - 1, 10) do
  begin
    MaxGap := Max(MaxGap, (Stamps[I] - Stamps[I - 1]) * 1000.0 / Freq);
    if I > 1 then S := S + ',';
    S := S + Format('%.0f', [(Stamps[I] - Stamps[I - 1]) * 1000.0 / Freq]);
  end;
  S := S + Format('],"max_gap_first10_ms":%.0f', [MaxGap]);
  MaxGap := 0; Opt := '0';
  for I := 1 to Count - 1 do if (Stamps[I] - Stamps[I - 1]) * 1000.0 / Freq > MaxGap then begin MaxGap := (Stamps[I] - Stamps[I - 1]) * 1000.0 / Freq; Opt := AnsiString(IntToStr(I)); end;
  S := S + Format(',"max_gap_ms":%.0f,"max_gap_at_frame":%s,"at_ms":%.0f}', [MaxGap, string(Opt), (Stamps[StrToIntDef(string(Opt),0)] - T0) * 1000.0 / Freq]);
  Writeln(S.Replace(',', ',', [rfReplaceAll]));
end.
