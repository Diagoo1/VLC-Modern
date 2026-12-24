unit MediaInfoForm;

interface

uses SheetWindow, FactSheet, CurvedControls, Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls,
  Vcl.ComCtrls, Vcl.ExtCtrls, LibVLC;

type
  TFrmMediaInfo = class(TSheetWindow)
  private
    FFacts: TFactSheet;
    FCopy: TPlayerTextButton;
    FText, FName: string;
    procedure CopyClick(Sender: TObject);
    procedure Tell(Lines: TStrings);
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure UpdateMediaInfo(const AFilePath: string; AMedia: Plibvlc_media_t; APlayer: Plibvlc_media_player_t);
  end;

var
  FrmMediaInfo: TFrmMediaInfo;

implementation

uses PlayerDialogs, PlayerLanguage, IconSets, Vcl.Clipbrd, System.Math, VideoPlaybackPolicy;

constructor TFrmMediaInfo.Create(AOwner: TComponent);
begin
  CreateSheet(AOwner, 'Media information', 720);
  FHigh := 540;
  FSizable := True;
  FFacts := TFactSheet.Create(Self);
  FFacts.Parent := FSheet;
  FCopy := NewButton('Copy', CopyClick);
  FCopy.UseGlyph(ugPaste);
  Dress([]);
end;

function TFrmMediaInfo.Arrange: Integer;
begin
  Place(FFacts, SheetEdge - 4, StripHigh, FWide - SheetEdge, FHigh - StripHigh - SheetEdge + 4);
  Strip([FCopy]);
  Result := FHigh;
end;

procedure TFrmMediaInfo.DrawSheet(Canvas: TCanvas);
begin
  if FName = '' then DrawStrip(Canvas, Translate('Nothing is playing.')) else DrawStrip(Canvas, FName);
end;

procedure TFrmMediaInfo.CopyClick(Sender: TObject);
begin Clipboard.AsText := FText; end;

// 'Audio Track #1': the words are translated, the number stays.
function NameOf(const Text: string): string;
begin
  var At := Pos(' #', Text);
  if At = 0 then Exit(Translate(Text));
  Result := Translate(Copy(Text, 1, At - 1)) + Copy(Text, At, MaxInt);
end;

// The report in groups: an empty line, then the name of the next one.
procedure TFrmMediaInfo.Tell(Lines: TStrings);
const
  Glyphs: array[0..6] of TUiGlyph = (ugFileLink, ugLayers, ugFilm, ugAudio, ugCaptions, ugChip, ugInfo);
begin
  FText := Lines.Text;
  FFacts.Clear;
  FFacts.Group(Translate('File'), ugFilm);
  var Which := 0; var Head := False;
  for var I := 0 to Lines.Count - 1 do
  begin
    var Line := Lines[I].Trim;
    if Line = '' then begin Head := True; Continue; end;
    if Head then
    begin
      Head := False;
      Which := Min(Which + 1, High(Glyphs));
      FFacts.Group(Line, Glyphs[Which]);
      Continue;
    end;
    var At := Pos(': ', Line);
    if Line.StartsWith('- ') then FFacts.Add('', Copy(Line, 3, MaxInt))
    else if (At > 1) and (At < 48) then FFacts.Add(NameOf(Copy(Line, 1, At - 1)), Copy(Line, At + 2, MaxInt))
    else FFacts.Add('', Line);
  end;
end;

procedure TFrmMediaInfo.UpdateMediaInfo(const AFilePath: string; AMedia: Plibvlc_media_t; APlayer: Plibvlc_media_player_t);
var
  W, H: Cardinal;
  DurationMs: Int64;
  AspectStr: PAnsiChar;
  AudioTrackCount, SpuTrackCount: Integer;
  AudioTracks, SpuTracks, CurTrack: Plibvlc_track_description_t;
  S: TStringList;
  procedure AddMeta(const Caption: string; Meta: libvlc_meta_t);
  var Value: string;
  begin
    Value := LibVLCMetadataText(AMedia, Ord(Meta));
    Value := LibVLCNetworkSafeTitle(Value, AFilePath);
    if Value <> '' then S.Add(Caption + LibVLCDiagnosticLocation(Value));
  end;
begin
  FName := '';
  if AFilePath <> '' then FName := ExtractFileName(LibVLCDiagnosticLocation(AFilePath).Replace('/', '\'));
  FSheet.Invalidate;
  S := TStringList.Create;
  try
    if AFilePath <> '' then S.Add('File Path: ' + LibVLCDiagnosticLocation(AFilePath));
    if FileExists(AFilePath) then
    begin
      var LSize: Int64 := 0;
      var FRec: TSearchRec;
      if FindFirst(AFilePath, faAnyFile, FRec) = 0 then
      begin
        LSize := FRec.Size;
        FindClose(FRec);
      end;
      S.Add(Format('File Size: %.2f MB (%d bytes)', [LSize / (1024 * 1024), LSize]));
    end;

    if AMedia <> nil then
    begin
      DurationMs := libvlc_media_get_duration(AMedia);
      if DurationMs > 0 then
      begin
        var Sec := DurationMs div 1000;
        var Hh := Sec div 3600;
        var Mm := (Sec mod 3600) div 60;
        var Ss := Sec mod 60;
        S.Add(Format('Duration: %.2d:%.2d:%.2d (%d ms)', [Hh, Mm, Ss, DurationMs]));
      end;

      AddMeta('Title: ', libvlc_meta_Title);
      AddMeta('Artist: ', libvlc_meta_Artist);
      AddMeta('Album: ', libvlc_meta_Album);
      AddMeta('Year / Date: ', libvlc_meta_Date);
    end;

    S.Add('');
    S.Add(Translate('Real Codec & Elementary Streams'));
    if (AMedia <> nil) and Assigned(libvlc_media_tracks_get) and Assigned(libvlc_media_tracks_release) then
    begin
      var TracksPtr: PPlibvlc_media_track_t := nil;
      var TrackCount := libvlc_media_tracks_get(AMedia, @TracksPtr);
      if (TrackCount > 0) and (TracksPtr <> nil) then
      begin
        try
          var PArr := TracksPtr;
          for var TI := 0 to Integer(Min(TrackCount, Cardinal(256))) - 1 do
          begin
            var Trk := PArr^;
            if Trk <> nil then
            begin
              var FourCCStr := string(AnsiChar(Trk^.i_codec and $FF)) +
                               string(AnsiChar((Trk^.i_codec shr 8) and $FF)) +
                               string(AnsiChar((Trk^.i_codec shr 16) and $FF)) +
                               string(AnsiChar((Trk^.i_codec shr 24) and $FF));
              var CodecDesc := FourCCStr;
              if Assigned(libvlc_media_get_codec_description) then
              begin
                var DescP := libvlc_media_get_codec_description(Trk^.i_type, Trk^.i_codec);
                if DescP <> nil then
                  CodecDesc := LibVLCDiagnosticLocation(UTF8ToString(DescP)) + ' [' + FourCCStr + ']';
              end;

              case Trk^.i_type of
                libvlc_track_video:
                begin
                  var VT := Plibvlc_video_track_t(Trk^.u_track);
                  var FPS := 0.0;
                  if (VT <> nil) and (VT^.i_frame_rate_den > 0) then
                    FPS := VT^.i_frame_rate_num / VT^.i_frame_rate_den;
                  if VT <> nil then
                    S.Add(Format('Video Track #%d: %s | %dx%d | %.3f fps | Bitrate: %d kbps',
                      [Trk^.i_id, CodecDesc, VT^.i_width, VT^.i_height, FPS, Trk^.i_bitrate div 1000]))
                  else
                    S.Add(Format('Video Track #%d: %s | Video details unavailable',
                      [Trk^.i_id, CodecDesc]));
                end;
                libvlc_track_audio:
                begin
                  var AT := Plibvlc_audio_track_t(Trk^.u_track);
                  if AT <> nil then
                    S.Add(Format('Audio Track #%d: %s | %d Hz | %d ch | Bitrate: %d kbps',
                      [Trk^.i_id, CodecDesc, AT^.i_rate, AT^.i_channels, Trk^.i_bitrate div 1000]))
                  else
                    S.Add(Format('Audio Track #%d: %s', [Trk^.i_id, CodecDesc]));
                end;
                libvlc_track_text:
                begin
                  var LangS := '';
                  if Trk^.psz_language <> nil then LangS := ' (' + LibVLCDiagnosticLocation(UTF8ToString(Trk^.psz_language)) + ')';
                  S.Add(Format('Subtitle Track #%d: %s%s', [Trk^.i_id, CodecDesc, LangS]));
                end;
              end;
            end;
            Inc(PArr);
          end;
        finally
          libvlc_media_tracks_release(TracksPtr, TrackCount);
        end;
      end
      else
        S.Add('Elementary Tracks: Parsing or stream metadata unavailable');
    end;

    S.Add('');
    S.Add(Translate('Video Stream Details'));
    if APlayer <> nil then
    begin
      W := 0;
      H := 0;
      if libvlc_video_get_size(APlayer, 0, @W, @H) = 0 then
        S.Add(Format('Resolution: %d x %d', [W, H]))
      else
        S.Add(Translate('Resolution: N/A (Audio or stream loading)'));

      AspectStr := libvlc_video_get_aspect_ratio(APlayer);
      if AspectStr <> nil then
      begin
        try S.Add('Aspect Ratio: ' + LibVLCDiagnosticLocation(UTF8ToString(AspectStr)));
        finally libvlc_free(AspectStr); end;
      end
      else
        S.Add(Translate('Aspect Ratio: Default / Auto'));

      S.Add(Format(Translate('Current Rate / Speed: %.2fx'), [libvlc_media_player_get_rate(APlayer)]));
    end;

    S.Add('');
    S.Add(Translate('Audio Streams'));
    if APlayer <> nil then
    begin
      AudioTrackCount := Max(0, libvlc_audio_get_track_count(APlayer));
      S.Add(Format(Translate('Total Audio Tracks: %d'), [AudioTrackCount]));
      var ActualDeviceID := '';
      if TryGetLibVLCAudioDevice(APlayer, ActualDeviceID) then
        S.Add('Observed audio output device: ' + ActualDeviceID)
      else
        S.Add('Observed audio output device: unavailable from the active output');
      S.Add('Bitstream / receiver codec capability: not established by the selected device name');
      S.Add(Format('Audio synchronization offset: %.1f ms', [libvlc_audio_get_delay(APlayer) / 1000.0]));
      AudioTracks := libvlc_audio_get_track_description(APlayer);
      CurTrack := AudioTracks;
      try
        var Shown := 0;
        while (CurTrack <> nil) and (Shown < 256) do
        begin
          var TrackName := '';
          if CurTrack^.psz_name <> nil then TrackName := LibVLCDiagnosticLocation(UTF8ToString(CurTrack^.psz_name));
          S.Add(Format('  - [ID %d] %s', [CurTrack^.i_id, TrackName]));
          Inc(Shown); CurTrack := CurTrack^.p_next;
        end;
      finally
        if AudioTracks <> nil then libvlc_track_description_list_release(AudioTracks);
      end;
    end;

    S.Add('');
    S.Add(Translate('Subtitles (SPU Streams)'));
    if APlayer <> nil then
    begin
      SpuTrackCount := Max(0, libvlc_video_get_spu_count(APlayer));
      S.Add(Format(Translate('Total Subtitle Tracks: %d'), [SpuTrackCount]));
      SpuTracks := libvlc_video_get_spu_description(APlayer);
      CurTrack := SpuTracks;
      try
        var Shown := 0;
        while (CurTrack <> nil) and (Shown < 256) do
        begin
          var TrackName := '';
          if CurTrack^.psz_name <> nil then TrackName := LibVLCDiagnosticLocation(UTF8ToString(CurTrack^.psz_name));
          S.Add(Format('  - [ID %d] %s', [CurTrack^.i_id, TrackName]));
          Inc(Shown); CurTrack := CurTrack^.p_next;
        end;
      finally
        if SpuTracks <> nil then libvlc_track_description_list_release(SpuTracks);
      end;
    end;

    S.Add('');
    S.Add(Translate('Stream & Decoder Performance'));
    if AMedia <> nil then
    begin
      var Stats: TLibVLCMediaStats;
      FillChar(Stats, SizeOf(Stats), 0);
      if Assigned(libvlc_media_get_stats) and (libvlc_media_get_stats(AMedia, @Stats) <> 0) then
      begin
        if not IsNan(Stats.InputBitrate) and not IsInfinite(Stats.InputBitrate) and (Stats.InputBitrate >= 0) then
          S.Add(Format('Input Bitrate: %.1f kbps (%.2f Mbps)', [Stats.InputBitrate * 8000.0, Stats.InputBitrate * 8.0]));
        if not IsNan(Stats.DemuxBitrate) and not IsInfinite(Stats.DemuxBitrate) and (Stats.DemuxBitrate >= 0) then
          S.Add(Format('Demux Bitrate: %.1f kbps', [Stats.DemuxBitrate * 8000.0]));
        if Stats.ReadBytes >= 0 then
          S.Add(Format('Data Read: %.2f MB (%d bytes)', [Stats.ReadBytes / (1024.0 * 1024.0), Stats.ReadBytes]))
        else S.Add('Data Read: unavailable (LibVLC 3 counter range exceeded)');
        S.Add(Format('Video Frames Displayed: %d frames', [Stats.DisplayedPictures]));
        S.Add(Format('Video Frames Dropped / Lost: %d frames', [Stats.LostPictures]));
        if (Stats.DisplayedPictures >= 0) and (Stats.LostPictures >= 0) and
           (Int64(Stats.DisplayedPictures) + Stats.LostPictures > 0) then
        begin
          var DropRate := (Stats.LostPictures / (Int64(Stats.DisplayedPictures) + Stats.LostPictures)) * 100.0;
          S.Add(Format('Dropped Frames Ratio (input lifetime): %.2f%%', [DropRate]));
        end
        else
          S.Add('Dropped Frames Ratio: N/A (no complete frame samples)');
        S.Add(Format('Audio Buffers Played: %d buffers', [Stats.PlayedAudioBuffers]));
        S.Add(Format('Audio Buffers Lost: %d buffers', [Stats.LostAudioBuffers]));
      end
      else
        S.Add('Performance Statistics: Not available from this input');
    end;

    S.Add('');
    S.Add(Translate('VLC Engine'));
    if IsLibVLCLoaded then
    begin
      S.Add('VLC Core Version: ' + LibVLCLoadedVersion);
      S.Add('Decoder: not reported by the LibVLC 3 public statistics API');
      S.Add('Output precision / HDR: not reported by this LibVLC 3 public track ABI');
      S.Add('Native Direct3D11 can handle HDR output / tone mapping; source, display and driver still determine the result');
      var NativeReason := '';
      if NativeSDROutputAvailable(LibVLCLoadedVersion, ReadPlaybackDeviceProfile, NativeReason) then
        S.Add('Native SDR output option: available; active color output is not verified by this diagnostic')
      else
        S.Add('Native SDR output option: ' + NativeReason);
    end
    else
      S.Add('VLC Core: Not Loaded');

    for var I:=S.Count-1 downto 0 do
      if S[I].StartsWith('===') then S.Delete(I)
      else if S[I].StartsWith('--- ') then S[I]:=S[I].Replace('---','').Trim;
    Tell(S);
  finally
    S.Free;
  end;
end;

end.
