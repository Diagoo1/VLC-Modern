unit GifMaker;

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.SyncObjs,
  System.IOUtils, System.Types, System.Math, Vcl.Graphics, Vcl.Imaging.GIFImg, LibVLC, MediaExportJobs, MediaWorkCoordinator;

type
  TGifProgress = reference to procedure(Current, Total: Integer);
  TGifComplete = reference to procedure(const OutputPath: string; Success: Boolean; const ErrorMsg: string);

  TGifMaker = class
  public
    class function BuildAndSaveGif(
      const ADestFolder: string;
      const ABaseName: string;
      const AFrames: TArray<TBitmap>;
      AFps: Integer;
      const Cancel: TFunc<Boolean> = nil
    ): string;

    class function GenerateGifAsync(
      AInstance: Plibvlc_instance_t;
      const AFilePath: string;
      const ADestFolder: string;
      AStartMs: Int64;
      ADurationMs: Int64;
      AFps: Integer = 10;
      AWidth: Integer = 480;
      OnProgress: TGifProgress = nil;
      OnComplete: TGifComplete = nil
    ): IMediaExportJob;
  end;

implementation

type
  TLock = function(Opaque: Pointer; Planes: PPointer): Pointer; cdecl;
  TUnlock = procedure(Opaque, Picture: Pointer; Planes: PPointer); cdecl;
  TDisplay = procedure(Opaque, Picture: Pointer); cdecl;
  TSetCallbacks = procedure(Player: Plibvlc_media_player_t; Lock: TLock;
    Unlock: TUnlock; Display: TDisplay; Opaque: Pointer); cdecl;
  TSetFormat = procedure(Player: Plibvlc_media_player_t; Chroma: PAnsiChar;
    Width, Height, Pitch: Cardinal); cdecl;

  TGifFrameContext = record
    Plane: Pointer;
    FrameBytes: TBytes;
    Guard: TCriticalSection;
    ReadyEvent: TEvent;
    FrameReady: Boolean;
    Width: Integer;
    Height: Integer;
  end;
  PGifFrameContext = ^TGifFrameContext;

function GifLock(Opaque: Pointer; Planes: PPointer): Pointer; cdecl;
var
  Ctx: PGifFrameContext;
begin
  Ctx := PGifFrameContext(Opaque);
  Ctx.Guard.Enter;
  Planes^ := Ctx.Plane;
  Result := nil;
end;

procedure GifUnlock(Opaque, Picture: Pointer; Planes: PPointer); cdecl;
var
  Ctx: PGifFrameContext;
begin
  Ctx := PGifFrameContext(Opaque);
  if (Ctx <> nil) and (Ctx.Guard <> nil) then
  begin
    try
      Move(Ctx.Plane^, Ctx.FrameBytes[0], Ctx.Width * Ctx.Height * 4);
      Ctx.FrameReady := True;
      if Ctx.ReadyEvent <> nil then Ctx.ReadyEvent.SetEvent;
    finally
      Ctx.Guard.Leave;
    end;
  end;
end;

procedure GifDisplay(Opaque, Picture: Pointer); cdecl;
begin
end;

class function TGifMaker.BuildAndSaveGif(
  const ADestFolder: string;
  const ABaseName: string;
  const AFrames: TArray<TBitmap>;
  AFps: Integer;
  const Cancel: TFunc<Boolean>
): string;
var
  Gif: TGIFImage;
  GCE: TGIFGraphicControlExtension;
  LoopExt: TGIFAppExtNSLoop;
  I, DelayVal: Integer;
  OutFileName, OutPath: string;
begin
  Result := '';
  if Length(AFrames) = 0 then Exit;

  if not TDirectory.Exists(ADestFolder) then
    TDirectory.CreateDirectory(ADestFolder);

  OutFileName := Format('Animation_%s_%s.gif', [
    TPath.GetFileNameWithoutExtension(ABaseName),
    FormatDateTime('yyyymmdd_hhnnss_zzz', Now) + '_' + Copy(TGUID.NewGuid.ToString, 2, 8)
  ]);
  OutPath := TPath.Combine(ADestFolder, OutFileName);

  Gif := TGIFImage.Create;
  try
    DelayVal := EnsureRange(Round(100 / Max(1, AFps)), 1, 100);

    for I := 0 to High(AFrames) do
    begin
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('GIF export cancelled');
      Gif.Add(AFrames[I]);
      GCE := TGIFGraphicControlExtension.Create(Gif.Images[I]);
      GCE.Delay := DelayVal;
      GCE.Disposal := dmNone;
      Gif.Images[I].Extensions.Add(GCE);
    end;

    // Infinite looping extension
    LoopExt := TGIFAppExtNSLoop.Create(Gif.Images[0]);
    LoopExt.Loops := 0; // 0 = Loop continuously
    Gif.Images[0].Extensions.Add(LoopExt);

    Gif.OptimizeColorMap;
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('GIF export cancelled');
    var Temp := OutPath + '.partial';
    try
      Gif.SaveToFile(Temp);
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('GIF export cancelled');
      if not MoveFileEx(PChar(Temp), PChar(OutPath), MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    finally System.SysUtils.DeleteFile(Temp); end;
    Result := OutPath;
  finally
    Gif.Free;
  end;
end;

class function TGifMaker.GenerateGifAsync(
  AInstance: Plibvlc_instance_t;
  const AFilePath, ADestFolder: string;
  AStartMs, ADurationMs: Int64;
  AFps, AWidth: Integer;
  OnProgress: TGifProgress;
  OnComplete: TGifComplete
): IMediaExportJob;
begin
  // Bounds are applied before multiplication/allocation, including API callers.
  AFps := EnsureRange(AFps, 1, 15);
  AWidth := (EnsureRange(AWidth, 160, 640) div 8) * 8;
  ADurationMs := EnsureRange(ADurationMs, Int64(250), Int64(6000));
  AStartMs := Max(Int64(0), AStartMs);
  if MediaWorkSnapshot.Constrained then
  begin AFps := Min(AFps, 6); AWidth := Min(AWidth, 320); end;
  Result := StartMediaExport(AInstance,
    procedure(const Job: IMediaExportJob)
    var
      SetCallbacks: TSetCallbacks;
      SetFormat: TSetFormat;
      Media: Plibvlc_media_t;
      Player: Plibvlc_media_player_t;
      Context: TGifFrameContext;
      Frames: TArray<TBitmap>;
      RawPixels: TBytes;
      TotalMs, StepMs, TargetTime: Int64;
      FrameCount, FrameW, FrameH: Integer;
      FinalPath, ErrorText: string;
    begin
      Media := nil; Player := nil;
      Context := Default(TGifFrameContext);
      FinalPath := ''; ErrorText := '';
      try
        try
          Job.CheckCancelled;
          if not TFile.Exists(AFilePath) then raise EInOutError.Create('Media file not found');
          @SetCallbacks := GetProcAddress(Job.ModuleHandle, 'libvlc_video_set_callbacks');
          @SetFormat := GetProcAddress(Job.ModuleHandle, 'libvlc_video_set_format');
          if not Assigned(SetCallbacks) or not Assigned(SetFormat) then
            raise EInvalidOperation.Create('VLC video callback APIs are unavailable');
          FrameCount := EnsureRange(Round((ADurationMs / 1000) * AFps), 4, 60);
          StepMs := Max(Int64(50), ADurationMs div FrameCount);
          // The output geometry stays equal to the callback buffer geometry.
          // Source aspect metadata must never resize only the copying loop.
          FrameW := AWidth; FrameH := (AWidth * 9) div 16;
          Context.Width := FrameW; Context.Height := FrameH;
          Context.Guard := TCriticalSection.Create;
          Context.ReadyEvent := TEvent.Create(nil, True, False, '');
          SetLength(RawPixels, FrameW * FrameH * 4 + 64);
          Context.Plane := Pointer((NativeUInt(@RawPixels[0]) + 31) and not NativeUInt(31));
          SetLength(Context.FrameBytes, FrameW * FrameH * 4);
          Player := libvlc_media_player_new(Job.Instance);
          if Player = nil then raise EInvalidOperation.Create('Failed to create capture player');
          Media := libvlc_media_new_path(Job.Instance, PAnsiChar(UTF8Encode(AFilePath)));
          if Media = nil then raise EInvalidOperation.Create('Failed to open media');
          for var Option in TArray<string>.Create(':no-audio', ':no-sub-autodetect-file',
            ':no-osd', ':no-spu', ':avcodec-hw=none') do
            libvlc_media_add_option(Media, PAnsiChar(UTF8Encode(Option)));
          libvlc_media_player_set_media(Player, Media);
          SetCallbacks(Player, GifLock, GifUnlock, nil, @Context);
          SetFormat(Player, 'RV32', FrameW, FrameH, FrameW * 4);
          if libvlc_media_player_play(Player) <> 0 then
            raise EInvalidOperation.Create('The capture player could not start');
          TotalMs := 0;
          for var I := 1 to 20 do
          begin
            Job.CheckCancelled; Sleep(50);
            if Assigned(libvlc_media_player_get_length) then TotalMs := libvlc_media_player_get_length(Player);
            if TotalMs > 0 then Break;
          end;
          if TotalMs <= 0 then raise EInvalidOperation.Create('Video duration is unavailable');
          SetLength(Frames, FrameCount);
          for var I := 0 to FrameCount - 1 do
          begin
            Job.CheckCancelled;
            Job.YieldForPlayback(Player);
            TargetTime := Min(AStartMs + (I * StepMs), Max(Int64(0), TotalMs - 100));
            Context.Guard.Enter;
            try
              Context.FrameReady := False;
              Context.ReadyEvent.ResetEvent;
            finally Context.Guard.Leave; end;
            libvlc_media_player_set_time(Player, TargetTime);
            var HaveFrame := Job.WaitFrame(Context.ReadyEvent, 800);
            var Bitmap := TBitmap.Create;
            Frames[I] := Bitmap;
            Bitmap.PixelFormat := pf32bit;
            Bitmap.SetSize(FrameW, FrameH);
            if HaveFrame then
            begin
              Context.Guard.Enter;
              try
                for var Y := 0 to FrameH - 1 do
                  Move(Context.FrameBytes[Y * FrameW * 4], Bitmap.ScanLine[Y]^, FrameW * 4);
              finally Context.Guard.Leave; end;
            end
            else
            begin
              Bitmap.Canvas.Brush.Color := RGB(20, 20, 20);
              Bitmap.Canvas.FillRect(Rect(0, 0, FrameW, FrameH));
            end;
            if Assigned(OnProgress) then
            begin
              var Current := I + 1; var Total := FrameCount;
              Job.Post(procedure begin OnProgress(Current, Total); end);
            end;
          end;
          // Stop/release BEFORE the plane, guard and event can be destroyed.
          libvlc_media_player_stop(Player);
          libvlc_media_player_release(Player); Player := nil;
          Job.CheckCancelled;
          FinalPath := BuildAndSaveGif(ADestFolder, AFilePath, Frames, AFps,
            function: Boolean begin Result := Job.Cancelled; end);
          if FinalPath = '' then ErrorText := 'Failed to save animated GIF';
        finally
          if Player <> nil then
          begin
            libvlc_media_player_stop(Player);
            libvlc_media_player_release(Player);
          end;
          if Media <> nil then libvlc_media_release(Media);
          for var Bitmap in Frames do Bitmap.Free;
          // RawPixels finalizes only after the native callbacks have stopped.
          Context.ReadyEvent.Free; Context.Guard.Free;
        end;
      except
        on E: EAbort do Exit;
        on E: Exception do ErrorText := 'The GIF capture could not be completed.';
      end;
      if Assigned(OnComplete) then
        Job.Post(procedure begin OnComplete(FinalPath, (FinalPath <> '') and (ErrorText = ''), ErrorText); end);
    end);
end;

end.
