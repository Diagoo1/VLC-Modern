unit LibVLC;

{$MINENUMSIZE 4} // Public C enums are 32-bit on both Win32 and Win64.
{$ALIGN 8}       // Native MSVC/MinGW struct pointer alignment, never packed.

{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF}

interface

uses
  Winapi.Windows, System.SysUtils;

type
  Plibvlc_instance_t = Pointer;
  Plibvlc_media_t = Pointer;
  Plibvlc_media_player_t = Pointer;
  Plibvlc_equalizer_t = Pointer;
  Plibvlc_renderer_discoverer_t = Pointer;
  Plibvlc_renderer_item_t = Pointer;
  Plibvlc_event_manager_t = Pointer;

  Plibvlc_event_t = ^libvlc_event_t;
  libvlc_event_t = record
    // Read-only prefix of libvlc_event_t. Renderer callbacks use its first union
    // pointer member; never allocate this prefix as the complete native union.
    i_type: Integer;
    p_obj: Pointer;
    u_ptr: Pointer;
  end;
  libvlc_callback_t = procedure(p_event: Plibvlc_event_t; p_user_data: Pointer); cdecl;
  PLibVLCUInt64 = ^UInt64;
  TLibVLCMediaOpenCB = function(Opaque: Pointer; Data: PPointer; Size: PLibVLCUInt64): Integer; cdecl;
  TLibVLCMediaReadCB = function(Opaque: Pointer; Buffer: PByte; Length: NativeUInt): NativeInt; cdecl;
  TLibVLCMediaSeekCB = function(Opaque: Pointer; Offset: UInt64): Integer; cdecl;
  TLibVLCMediaCloseCB = procedure(Opaque: Pointer); cdecl;


  Plibvlc_audio_track_t = ^libvlc_audio_track_t;
  libvlc_audio_track_t = record
    i_channels: Cardinal;
    i_rate: Cardinal;
  end;

  Plibvlc_video_track_t = ^libvlc_video_track_t;
  libvlc_video_track_t = record
    // Read-only LibVLC 3 prefix; the loader rejects other major ABIs.
    // Native struct continues with projection/viewpoint. Never allocate this
    // prefix as a complete native video-track object.
    i_height: Cardinal;
    i_width: Cardinal;
    i_sar_num: Cardinal;
    i_sar_den: Cardinal;
    i_frame_rate_num: Cardinal;
    i_frame_rate_den: Cardinal;
    i_orientation: Integer; // C enum, offset 24; orientations 4..7 swap axes.
  end;

  Plibvlc_media_track_t = ^libvlc_media_track_t;
  PPlibvlc_media_track_t = ^Plibvlc_media_track_t;
  PPPlibvlc_media_track_t = ^PPlibvlc_media_track_t;
  libvlc_media_track_t = record
    i_codec: Cardinal;
    i_original_fourcc: Cardinal;
    i_id: Integer;
    i_type: Integer; // libvlc_track_type_t: unknown=-1, audio=0, video=1, text=2
    i_profile: Integer;
    i_level: Integer;
    u_track: Pointer;
    i_bitrate: Cardinal;
    psz_language: PAnsiChar;
    psz_description: PAnsiChar;
  end;
  TLibVLCMediaStats = record
    ReadBytes: Integer;
    InputBitrate: Single;
    DemuxReadBytes: Integer;
    DemuxBitrate: Single;
    DemuxCorrupted, DemuxDiscontinuity: Integer;
    DecodedVideo, DecodedAudio: Integer;
    DisplayedPictures, LostPictures: Integer;
    PlayedAudioBuffers, LostAudioBuffers: Integer;
    SentPackets, SentBytes: Integer;
    SendBitrate: Single;
  end;
  PLibVLCMediaStats = ^TLibVLCMediaStats;

  libvlc_state_t = (
    libvlc_NothingSpecial = 0,
    libvlc_Opening = 1,
    libvlc_Buffering = 2,
    libvlc_Playing = 3,
    libvlc_Paused = 4,
    libvlc_Stopped = 5,
    libvlc_Ended = 6,
    libvlc_Error = 7
  );

  libvlc_meta_t = (
    libvlc_meta_Title = 0,
    libvlc_meta_Artist = 1,
    libvlc_meta_Genre = 2,
    libvlc_meta_Copyright = 3,
    libvlc_meta_Album = 4,
    libvlc_meta_TrackNumber = 5,
    libvlc_meta_Description = 6,
    libvlc_meta_Rating = 7,
    libvlc_meta_Date = 8,
    libvlc_meta_Setting = 9,
    libvlc_meta_URL = 10,
    libvlc_meta_Language = 11,
    libvlc_meta_NowPlaying = 12,
    libvlc_meta_Publisher = 13,
    libvlc_meta_EncodedBy = 14,
    libvlc_meta_ArtworkURL = 15,
    libvlc_meta_TrackID = 16,
    libvlc_meta_TrackTotal = 17,
    libvlc_meta_Director = 18,
    libvlc_meta_Season = 19,
    libvlc_meta_Episode = 20,
    libvlc_meta_ShowName = 21,
    libvlc_meta_Actors = 22,
    libvlc_meta_AlbumArtist = 23,
    libvlc_meta_DiscNumber = 24,
    libvlc_meta_DiscTotal = 25
  );

  libvlc_chapter_description_t = record
    i_time_offset: Int64;
    i_duration: Int64;
    psz_name: PAnsiChar;
  end;
  Plibvlc_chapter_description_t = ^libvlc_chapter_description_t;
  PPlibvlc_chapter_description_t = ^Plibvlc_chapter_description_t;
  Plibvlc_track_description_t = ^libvlc_track_description_t;
  libvlc_track_description_t = record
    i_id: Integer;
    psz_name: PAnsiChar;
    p_next: Plibvlc_track_description_t;
  end;

  Plibvlc_audio_output_device_t = ^libvlc_audio_output_device_t;
  libvlc_audio_output_device_t = record
    p_next: Plibvlc_audio_output_device_t;
    psz_device: PAnsiChar;
    psz_description: PAnsiChar;
  end;

const
  libvlc_adjust_Enable     = 0;
  libvlc_adjust_Contrast   = 1;
  libvlc_adjust_Brightness = 2;
  libvlc_adjust_Hue        = 3;
  libvlc_adjust_Saturation = 4;
  libvlc_adjust_Gamma      = 5;

  libvlc_AudioChannel_Error   = -1;
  libvlc_AudioChannel_Stereo  = 1;
  libvlc_AudioChannel_RStereo = 2;
  libvlc_AudioChannel_Left    = 3;
  libvlc_AudioChannel_Right   = 4;
  libvlc_AudioChannel_Dolbys  = 5;

  libvlc_track_unknown = -1;
  libvlc_track_audio   = 0;
  libvlc_track_video   = 1;
  libvlc_track_text    = 2;

  libvlc_RendererDiscovererItemAdded   = $502;
  libvlc_RendererDiscovererItemDeleted = $503;

var
  libvlc_video_set_mouse_input: procedure(p_mi: Plibvlc_media_player_t; on_: Cardinal); cdecl;
  libvlc_video_set_key_input: procedure(p_mi: Plibvlc_media_player_t; on_: Cardinal); cdecl;
  libvlc_video_set_callbacks: procedure(p_mi: Plibvlc_media_player_t;
    Lock, Unlock, Display, Opaque: Pointer); cdecl;
  libvlc_video_set_format_callbacks: procedure(p_mi: Plibvlc_media_player_t;
    Setup, Cleanup: Pointer); cdecl;
  // Core Functions
  libvlc_new: function(argc: Integer; argv: PPAnsiChar): Plibvlc_instance_t; cdecl;
  libvlc_retain: procedure(p_instance: Plibvlc_instance_t); cdecl;
  libvlc_release: procedure(p_instance: Plibvlc_instance_t); cdecl;
  libvlc_get_version: function: PAnsiChar; cdecl;
  libvlc_errmsg: function: PAnsiChar; cdecl;
  libvlc_clearerr: procedure; cdecl;
  libvlc_free: procedure(ptr: Pointer); cdecl;
  libvlc_media_player_is_seekable: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_media_get_stats: function(p_md: Plibvlc_media_t; Stats: PLibVLCMediaStats): Integer; cdecl;

  // Media
  libvlc_media_new_path: function(p_instance: Plibvlc_instance_t; path: PAnsiChar): Plibvlc_media_t; cdecl;
  libvlc_media_new_location: function(p_instance: Plibvlc_instance_t; mrl: PAnsiChar): Plibvlc_media_t; cdecl;
  libvlc_media_release: procedure(p_md: Plibvlc_media_t); cdecl;
  libvlc_media_retain: procedure(p_md: Plibvlc_media_t); cdecl;
  libvlc_media_get_duration: function(p_md: Plibvlc_media_t): Int64; cdecl;
  libvlc_media_parse: procedure(p_md: Plibvlc_media_t); cdecl;
  libvlc_media_parse_with_options: function(p_md: Plibvlc_media_t; parse_flag: Cardinal; timeout: Integer): Integer; cdecl;
  libvlc_media_get_meta: function(p_md: Plibvlc_media_t; e_meta: Integer): PAnsiChar; cdecl;
  libvlc_media_set_meta: procedure(p_md: Plibvlc_media_t; e_meta: Integer; psz_value: PAnsiChar); cdecl;
  libvlc_media_save_meta: function(p_md: Plibvlc_media_t): Integer; cdecl;
  libvlc_media_add_option: procedure(p_md: Plibvlc_media_t; psz_options: PAnsiChar); cdecl;
  libvlc_media_add_option_flag: procedure(p_md: Plibvlc_media_t; psz_options: PAnsiChar; i_flags: Cardinal); cdecl;

  // Optional bounded custom input; callbacks and opaque must outlive the media.
  libvlc_media_new_callbacks: function(p_instance: Plibvlc_instance_t;
    OpenCB: TLibVLCMediaOpenCB; ReadCB: TLibVLCMediaReadCB;
    SeekCB: TLibVLCMediaSeekCB; CloseCB: TLibVLCMediaCloseCB;
    Opaque: Pointer): Plibvlc_media_t; cdecl;

  // Optional pre-play external audio/subtitle attachment (LibVLC 3).
  libvlc_media_slaves_add: function(p_md: Plibvlc_media_t; i_type: Integer;
    i_priority: Cardinal; psz_uri: PAnsiChar): Integer; cdecl;

  // Media Player
  libvlc_media_player_new: function(p_instance: Plibvlc_instance_t): Plibvlc_media_player_t; cdecl;
  libvlc_media_player_new_from_media: function(p_md: Plibvlc_media_t): Plibvlc_media_player_t; cdecl;
  libvlc_media_player_release: procedure(p_mi: Plibvlc_media_player_t); cdecl;
  libvlc_media_player_set_media: procedure(p_mi: Plibvlc_media_player_t; p_md: Plibvlc_media_t); cdecl;
  libvlc_media_player_get_media: function(p_mi: Plibvlc_media_player_t): Plibvlc_media_t; cdecl;
  libvlc_media_player_set_hwnd: procedure(p_mi: Plibvlc_media_player_t; drawable: Pointer); cdecl;
  libvlc_media_player_get_hwnd: function(p_mi: Plibvlc_media_player_t): Pointer; cdecl;
  libvlc_media_player_play: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_media_player_pause: procedure(p_mi: Plibvlc_media_player_t); cdecl;
  libvlc_media_player_set_pause: procedure(p_mi: Plibvlc_media_player_t; do_pause: Integer); cdecl;
  libvlc_media_player_stop: procedure(p_mi: Plibvlc_media_player_t); cdecl;
  libvlc_media_player_is_playing: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_media_player_get_state: function(p_mi: Plibvlc_media_player_t): libvlc_state_t; cdecl;
  libvlc_media_player_get_length: function(p_mi: Plibvlc_media_player_t): Int64; cdecl;
  libvlc_media_player_get_time: function(p_mi: Plibvlc_media_player_t): Int64; cdecl;
  libvlc_media_player_set_time: procedure(p_mi: Plibvlc_media_player_t; i_time: Int64); cdecl;
  libvlc_media_player_get_position: function(p_mi: Plibvlc_media_player_t): Single; cdecl;
  libvlc_media_player_set_position: procedure(p_mi: Plibvlc_media_player_t; f_pos: Single); cdecl;
  libvlc_media_player_get_rate: function(p_mi: Plibvlc_media_player_t): Single; cdecl;
  libvlc_media_player_set_rate: function(p_mi: Plibvlc_media_player_t; rate: Single): Integer; cdecl;
  libvlc_media_player_next_frame: procedure(p_mi: Plibvlc_media_player_t); cdecl;
  libvlc_media_player_get_fps: function(p_mi: Plibvlc_media_player_t): Single; cdecl;
  libvlc_media_get_mrl: function(p_md: Plibvlc_media_t): PAnsiChar; cdecl;
  libvlc_media_player_add_slave: function(p_mi: Plibvlc_media_player_t; i_type: Integer; psz_uri: PAnsiChar; b_select: Boolean): Integer; cdecl;
  libvlc_media_player_get_chapter: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_media_player_get_chapter_count: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_media_player_set_chapter: procedure(p_mi: Plibvlc_media_player_t; i_chapter: Integer); cdecl;
  libvlc_media_player_next_chapter: procedure(p_mi: Plibvlc_media_player_t); cdecl;
  libvlc_media_player_previous_chapter: procedure(p_mi: Plibvlc_media_player_t); cdecl;
  libvlc_media_player_get_title: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_media_player_get_title_count: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_media_player_set_title: procedure(p_mi: Plibvlc_media_player_t; i_title: Integer); cdecl;
  libvlc_media_player_get_full_chapter_descriptions: function(p_mi: Plibvlc_media_player_t; i_chapters_of_title: Integer; pp_chapters: Pointer): Integer; cdecl;
  libvlc_chapter_descriptions_release: procedure(p_chapters: Pointer; i_count: Cardinal); cdecl;
  libvlc_media_player_navigate: procedure(p_mi: Plibvlc_media_player_t; navigate: Cardinal); cdecl;

  // Video
  libvlc_video_get_track: function(Player: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_video_get_size: function(p_mi: Plibvlc_media_player_t; num: Cardinal; px, py: PCardinal): Integer; cdecl;
  libvlc_video_get_aspect_ratio: function(p_mi: Plibvlc_media_player_t): PAnsiChar; cdecl;
  libvlc_video_set_aspect_ratio: procedure(p_mi: Plibvlc_media_player_t; psz_aspect: PAnsiChar); cdecl;
  libvlc_video_get_scale: function(p_mi: Plibvlc_media_player_t): Single; cdecl;
  libvlc_video_set_scale: procedure(p_mi: Plibvlc_media_player_t; f_factor: Single); cdecl;
  libvlc_video_take_snapshot: function(p_mi: Plibvlc_media_player_t; num: Cardinal; psz_filepath: PAnsiChar; i_width, i_height: Cardinal): Integer; cdecl;
  libvlc_video_set_deinterlace: procedure(p_mi: Plibvlc_media_player_t; psz_mode: PAnsiChar); cdecl;
  libvlc_video_get_spu_count: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_video_get_spu_description: function(p_mi: Plibvlc_media_player_t): Plibvlc_track_description_t; cdecl;
  libvlc_video_get_spu: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_video_set_spu: function(p_mi: Plibvlc_media_player_t; i_spu: Integer): Integer; cdecl;
  libvlc_video_set_subtitle_file: function(p_mi: Plibvlc_media_player_t; psz_subtitle: PAnsiChar): Integer; cdecl;
  libvlc_video_get_spu_delay: function(p_mi: Plibvlc_media_player_t): Int64; cdecl;
  libvlc_video_set_spu_delay: function(p_mi: Plibvlc_media_player_t; i_delay: Int64): Integer; cdecl;

  // Video Adjustments (Contrast, Brightness, Hue, Saturation, Gamma)
  libvlc_video_get_adjust_int: function(p_mi: Plibvlc_media_player_t; u_option: Cardinal): Integer; cdecl;
  libvlc_video_set_adjust_int: procedure(p_mi: Plibvlc_media_player_t; u_option: Cardinal; i_value: Integer); cdecl;
  libvlc_video_get_adjust_float: function(p_mi: Plibvlc_media_player_t; u_option: Cardinal): Single; cdecl;
  libvlc_video_set_adjust_float: procedure(p_mi: Plibvlc_media_player_t; u_option: Cardinal; f_value: Single); cdecl;
  libvlc_video_get_crop_geometry: function(p_mi: Plibvlc_media_player_t): PAnsiChar; cdecl;
  libvlc_video_set_crop_geometry: procedure(p_mi: Plibvlc_media_player_t; psz_geometry: PAnsiChar); cdecl;

  // Audio Channels (Stereo, Left, Right, Reverse)
  libvlc_audio_get_channel: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_audio_set_channel: function(p_mi: Plibvlc_media_player_t; channel: Integer): Integer; cdecl;
  libvlc_audio_output_set: function(p_mi: Plibvlc_media_player_t; name: PAnsiChar): Integer; cdecl;

  // Audio
  libvlc_audio_get_volume: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_audio_set_volume: function(p_mi: Plibvlc_media_player_t; i_volume: Integer): Integer; cdecl;
  libvlc_audio_get_mute: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_audio_set_mute: procedure(p_mi: Plibvlc_media_player_t; status: Integer); cdecl;
  libvlc_audio_toggle_mute: procedure(p_mi: Plibvlc_media_player_t); cdecl;
  libvlc_audio_get_track_count: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_audio_get_track_description: function(p_mi: Plibvlc_media_player_t): Plibvlc_track_description_t; cdecl;
  libvlc_audio_get_track: function(p_mi: Plibvlc_media_player_t): Integer; cdecl;
  libvlc_audio_set_track: function(p_mi: Plibvlc_media_player_t; i_track: Integer): Integer; cdecl;
  libvlc_audio_get_delay: function(p_mi: Plibvlc_media_player_t): Int64; cdecl;
  libvlc_audio_set_delay: function(p_mi: Plibvlc_media_player_t; i_delay: Int64): Integer; cdecl;
  libvlc_audio_output_device_enum: function(p_mi: Plibvlc_media_player_t): Plibvlc_audio_output_device_t; cdecl;
  libvlc_audio_output_device_list_release: procedure(p_list: Plibvlc_audio_output_device_t); cdecl;
  libvlc_audio_output_device_set: procedure(p_mi: Plibvlc_media_player_t; psz_audio_output: PAnsiChar; psz_device_id: PAnsiChar); cdecl;
  libvlc_audio_output_device_get: function(p_mi: Plibvlc_media_player_t): PAnsiChar; cdecl;

  // Equalizer
  libvlc_audio_equalizer_get_preset_count: function: Cardinal; cdecl;
  libvlc_audio_equalizer_get_preset_name: function(u_index: Cardinal): PAnsiChar; cdecl;
  libvlc_audio_equalizer_new_from_preset: function(u_index: Cardinal): Plibvlc_equalizer_t; cdecl;
  libvlc_audio_equalizer_new: function: Plibvlc_equalizer_t; cdecl;
  libvlc_audio_equalizer_release: procedure(p_equalizer: Plibvlc_equalizer_t); cdecl;
  libvlc_audio_equalizer_get_band_count: function: Cardinal; cdecl;
  libvlc_audio_equalizer_get_band_frequency: function(u_index: Cardinal): Single; cdecl;
  libvlc_audio_equalizer_set_preamp: function(p_equalizer: Plibvlc_equalizer_t; f_preamp: Single): Integer; cdecl;
  libvlc_audio_equalizer_get_preamp: function(p_equalizer: Plibvlc_equalizer_t): Single; cdecl;
  libvlc_audio_equalizer_set_amp_at_index: function(p_equalizer: Plibvlc_equalizer_t; f_amp: Single; u_band: Cardinal): Integer; cdecl;
  libvlc_audio_equalizer_get_amp_at_index: function(p_equalizer: Plibvlc_equalizer_t; u_band: Cardinal): Single; cdecl;
  libvlc_media_player_set_equalizer: function(p_mi: Plibvlc_media_player_t; p_equalizer: Plibvlc_equalizer_t): Integer; cdecl;

  // Track description release
  libvlc_track_description_list_release: procedure(p_td: Plibvlc_track_description_t); cdecl;

  // Renderer Discoverer (Chromecast / DLNA) & Events / Tracks
  libvlc_renderer_discoverer_new: function(p_inst: Plibvlc_instance_t; psz_name: PAnsiChar): Plibvlc_renderer_discoverer_t; cdecl;
  libvlc_renderer_discoverer_release: procedure(p_rd: Plibvlc_renderer_discoverer_t); cdecl;
  libvlc_renderer_discoverer_start: function(p_rd: Plibvlc_renderer_discoverer_t): Integer; cdecl;
  libvlc_renderer_discoverer_stop: procedure(p_rd: Plibvlc_renderer_discoverer_t); cdecl;
  libvlc_renderer_discoverer_event_manager: function(p_rd: Plibvlc_renderer_discoverer_t): Plibvlc_event_manager_t; cdecl;
  libvlc_renderer_item_name: function(p_item: Plibvlc_renderer_item_t): PAnsiChar; cdecl;
  libvlc_renderer_item_type: function(p_item: Plibvlc_renderer_item_t): PAnsiChar; cdecl;
  libvlc_renderer_item_hold: function(p_item: Plibvlc_renderer_item_t): Plibvlc_renderer_item_t; cdecl;
  libvlc_renderer_item_release: procedure(p_item: Plibvlc_renderer_item_t); cdecl;
  libvlc_media_player_set_renderer: function(p_mi: Plibvlc_media_player_t; p_item: Plibvlc_renderer_item_t): Integer; cdecl;
  libvlc_event_attach: function(p_event_manager: Plibvlc_event_manager_t; i_event_type: Integer; f_callback: libvlc_callback_t; p_user_data: Pointer): Integer; cdecl;
  libvlc_event_detach: procedure(p_event_manager: Plibvlc_event_manager_t; i_event_type: Integer; f_callback: libvlc_callback_t; p_user_data: Pointer); cdecl;
  libvlc_media_tracks_get: function(p_md: Plibvlc_media_t; tracks: PPPlibvlc_media_track_t): Cardinal; cdecl;
  libvlc_media_tracks_release: procedure(p_tracks: PPlibvlc_media_track_t; i_count: Cardinal); cdecl;
  libvlc_media_get_codec_description: function(i_type: Integer; i_codec: Cardinal): PAnsiChar; cdecl;

type
  TLibVLCCapabilities = record
    RendererDiscovery, PreparedSlaves, CustomMediaInput, AudioDeviceObservation: Boolean;
  end;

function LibVLCLoadError: string;
function LibVLCLoadedPath: string;
function LibVLCLoadedVersion: string;
function LibVLCCapabilities: TLibVLCCapabilities;
function LibVLCVersionSupported(const Version: string): Boolean;
function LibVLCDiagnosticLocation(const Location: string): string;
// LibVLC titles untagged network media with the URL's last segment, query
// included (signed tokens, client IP). Returns the title without query/fragment.
function LibVLCNetworkSafeTitle(const Title, Location: string): string;

procedure SetLibVLCPluginPath(const Directory: string);
function LoadLibVLC(const ADllPath: string = ''): Boolean;
procedure UnloadLibVLC;
function IsLibVLCLoaded: Boolean;
function PinLibVLCModule: HMODULE;
function LibVLCMetadataText(Media: Plibvlc_media_t; Meta: Integer): string;
// A successful setter request does not prove an output change. This optional
// LibVLC 3 getter observes the active identifier, not bitstream/codec capability.
function TryGetLibVLCAudioDevice(Player: Plibvlc_media_player_t; out DeviceID: string): Boolean;
// LibVLC 3 media players create their own empty "audio-filter" variable, which
// hides the --audio-filter passed to libvlc_new. Set the chain on the player.
function LibVLCSetPlayerAudioFilter(Player: Plibvlc_media_player_t; const Chain: string): Boolean;

implementation

uses System.Classes, System.StrUtils;

var
  hLibVLC: HMODULE = 0;
  hLibVLCCore: HMODULE = 0;
  BindingsReady: Boolean = False;
  LastLoadError, LoadedPath, LoadedVersion: string;
  Capabilities: TLibVLCCapabilities;

var VarSetChecked: function(Obj: Pointer; Name: PAnsiChar; VarType: Integer; Value: Int64): Integer; cdecl = nil;

function LibVLCSetPlayerAudioFilter(Player: Plibvlc_media_player_t; const Chain: string): Boolean;
const VLC_VAR_STRING = $0040;
begin
  Result := False;
  if (Player = nil) or not Assigned(VarSetChecked) then Exit;
  var Value := UTF8String(Chain); // LibVLC copies the string
  Result := VarSetChecked(Player, 'audio-filter', VLC_VAR_STRING, Int64(NativeUInt(PAnsiChar(Value)))) = 0;
end;

function GetProc(const AProcName: AnsiString): Pointer;
begin
  Result := GetProcAddress(hLibVLC, PAnsiChar(AProcName));
end;

function PutVLCEnvironment(Value: PAnsiChar): Integer; cdecl;
  external 'msvcrt.dll' name '_putenv';

procedure SetLibVLCPluginPath(const Directory: string);
begin
  // LibVLC 3 reads the C runtime environment, which is cached separately.
  PutVLCEnvironment(PAnsiChar(UTF8Encode('VLC_PLUGIN_PATH=' + Directory)));
  SetEnvironmentVariable('VLC_PLUGIN_PATH', PChar(Directory));
end;

procedure ClearBindings;
begin
  BindingsReady := False;
  Capabilities := Default(TLibVLCCapabilities);
  @libvlc_media_new_callbacks := nil;
  @libvlc_new := nil;
  @libvlc_free := nil;
  @libvlc_media_player_is_seekable := nil;
  @libvlc_media_get_stats := nil;
  @libvlc_video_set_mouse_input := nil;
  @libvlc_video_set_key_input := nil;
  @libvlc_video_set_callbacks := nil;
  @libvlc_video_set_format_callbacks := nil;
  @libvlc_retain := nil;
  @libvlc_release := nil;
  @libvlc_get_version := nil;
  @libvlc_errmsg := nil;
  @libvlc_clearerr := nil;
  @libvlc_media_new_path := nil;
  @libvlc_media_new_location := nil;
  @libvlc_media_release := nil;
  @libvlc_media_retain := nil;
  @libvlc_media_get_duration := nil;
  @libvlc_media_parse := nil;
  @libvlc_media_parse_with_options := nil;
  @libvlc_media_get_meta := nil;
  @libvlc_media_set_meta := nil;
  @libvlc_media_save_meta := nil;
  @libvlc_media_add_option := nil;
  @libvlc_media_add_option_flag := nil;
  @libvlc_media_player_new := nil;
  @libvlc_media_player_new_from_media := nil;
  @libvlc_media_player_release := nil;
  @libvlc_media_player_set_media := nil;
  @libvlc_media_player_get_media := nil;
  @libvlc_media_player_set_hwnd := nil;
  @libvlc_media_player_get_hwnd := nil;
  @libvlc_media_player_play := nil;
  @libvlc_media_player_pause := nil;
  @libvlc_media_player_set_pause := nil;
  @libvlc_media_player_stop := nil;
  @libvlc_media_player_is_playing := nil;
  @libvlc_media_player_get_state := nil;
  @libvlc_media_player_get_length := nil;
  @libvlc_media_player_get_time := nil;
  @libvlc_media_player_set_time := nil;
  @libvlc_media_player_get_position := nil;
  @libvlc_media_player_set_position := nil;
  @libvlc_media_player_get_rate := nil;
  @libvlc_media_player_set_rate := nil;
  @libvlc_media_player_next_frame := nil;
  @libvlc_media_player_get_fps := nil;
  @libvlc_media_get_mrl := nil;
  @libvlc_media_player_add_slave := nil;
  @libvlc_media_player_get_chapter := nil;
  @libvlc_media_player_get_chapter_count := nil;
  @libvlc_media_player_set_chapter := nil;
  @libvlc_media_player_next_chapter := nil;
  @libvlc_media_player_previous_chapter := nil;
  @libvlc_media_player_get_full_chapter_descriptions := nil;
  @libvlc_chapter_descriptions_release := nil;
  @libvlc_media_player_navigate := nil;
  @libvlc_media_player_get_title := nil;
  @libvlc_media_player_get_title_count := nil;
  @libvlc_media_player_set_title := nil;
  @libvlc_video_get_track := nil;
  @libvlc_video_get_size := nil;
  @libvlc_video_get_aspect_ratio := nil;
  @libvlc_video_set_aspect_ratio := nil;
  @libvlc_video_get_scale := nil;
  @libvlc_video_set_scale := nil;
  @libvlc_video_take_snapshot := nil;
  @libvlc_video_set_deinterlace := nil;
  @libvlc_video_get_spu_count := nil;
  @libvlc_video_get_spu_description := nil;
  @libvlc_video_get_spu := nil;
  @libvlc_video_set_spu := nil;
  @libvlc_video_set_subtitle_file := nil;
  @libvlc_video_get_spu_delay := nil;
  @libvlc_video_set_spu_delay := nil;
  @libvlc_video_get_adjust_int := nil;
  @libvlc_video_set_adjust_int := nil;
  @libvlc_video_get_adjust_float := nil;
  @libvlc_video_set_adjust_float := nil;
  @libvlc_video_get_crop_geometry := nil;
  @libvlc_video_set_crop_geometry := nil;
  @libvlc_audio_get_channel := nil;
  @libvlc_audio_set_channel := nil;
  @libvlc_audio_output_set := nil;
  @libvlc_audio_get_volume := nil;
  @libvlc_audio_set_volume := nil;
  @libvlc_audio_get_mute := nil;
  @libvlc_audio_set_mute := nil;
  @libvlc_audio_toggle_mute := nil;
  @libvlc_audio_get_track_count := nil;
  @libvlc_audio_get_track_description := nil;
  @libvlc_audio_get_track := nil;
  @libvlc_audio_set_track := nil;
  @libvlc_audio_get_delay := nil;
  @libvlc_audio_set_delay := nil;
  @libvlc_audio_output_device_enum := nil;
  @libvlc_audio_output_device_list_release := nil;
  @libvlc_audio_output_device_set := nil;
  @libvlc_audio_output_device_get := nil;
  @libvlc_audio_equalizer_get_preset_count := nil;
  @libvlc_audio_equalizer_get_preset_name := nil;
  @libvlc_audio_equalizer_new_from_preset := nil;
  @libvlc_audio_equalizer_new := nil;
  @libvlc_audio_equalizer_release := nil;
  @libvlc_audio_equalizer_get_band_count := nil;
  @libvlc_audio_equalizer_get_band_frequency := nil;
  @libvlc_audio_equalizer_set_preamp := nil;
  @libvlc_audio_equalizer_get_preamp := nil;
  @libvlc_audio_equalizer_set_amp_at_index := nil;
  @libvlc_audio_equalizer_get_amp_at_index := nil;
  @libvlc_media_player_set_equalizer := nil;
  @VarSetChecked := nil;
  @libvlc_track_description_list_release := nil;
  @libvlc_renderer_discoverer_new := nil;
  @libvlc_renderer_discoverer_release := nil;
  @libvlc_renderer_discoverer_start := nil;
  @libvlc_renderer_discoverer_stop := nil;
  @libvlc_renderer_discoverer_event_manager := nil;
  @libvlc_renderer_item_name := nil;
  @libvlc_renderer_item_type := nil;
  @libvlc_renderer_item_hold := nil;
  @libvlc_renderer_item_release := nil;
  @libvlc_media_player_set_renderer := nil;
  @libvlc_event_attach := nil;
  @libvlc_event_detach := nil;
  @libvlc_media_tracks_get := nil;
  @libvlc_media_tracks_release := nil;
  @libvlc_media_get_codec_description := nil;
  @libvlc_media_slaves_add := nil;
end;

function LibVLCLoadError: string;
begin Result := LastLoadError; end;

function LibVLCLoadedPath: string;
begin Result := LoadedPath; end;

function LibVLCLoadedVersion: string;
begin Result := LoadedVersion; end;

function LibVLCCapabilities: TLibVLCCapabilities;
begin Result := Capabilities; end;

function LibVLCVersionSupported(const Version: string): Boolean;
var Major, Minor, Patch, Stop: Integer; Parts: TArray<string>; Numeric: string;
begin
  // These bindings describe the LibVLC 3 ABI. LibVLC 4 changes API signatures.
  Result := False;
  if (Version = '') or (Length(Version) > 256) then Exit;
  Stop := Pos(' ', Version);
  if Stop = 0 then Stop := Length(Version) + 1;
  Numeric := Copy(Version, 1, Stop - 1);
  Parts := Numeric.Split(['.']);
  if Length(Parts) < 3 then Exit;
  if not TryStrToInt(Parts[0], Major) or not TryStrToInt(Parts[1], Minor) then Exit;
  // Release suffixes such as 3.0.23-1 do not change the ABI.
  Stop := 1;
  while (Stop <= Length(Parts[2])) and CharInSet(Parts[2][Stop], ['0'..'9']) do Inc(Stop);
  if not TryStrToInt(Copy(Parts[2], 1, Stop - 1), Patch) then Exit;
  Result := (Major = 3) and (Minor >= 0) and (Patch >= 0);
end;

function LibVLCNetworkSafeTitle(const Title, Location: string): string;
begin
  Result := Title;
  if Pos('://', Location) = 0 then Exit;
  while LastDelimiter('?#', Result) > 0 do Result := Copy(Result, 1, LastDelimiter('?#', Result) - 1);
end;
function LibVLCDiagnosticLocation(const Location: string): string;
var Delimiter: Integer; Scheme: string;
begin
  // Stream credentials can occur in ANY URL path, query or userinfo. Do not
  // attempt to guess secret parameter names or expose a portal's raw locator.
  Result := Location;
  Delimiter := Pos('://', Location);
  if Delimiter > 0 then
  begin
    Scheme := LowerCase(Copy(Location, 1, Delimiter - 1));
    if (Scheme = '') or (Length(Scheme) > 16) then Scheme := 'network';
    for var C in Scheme do
      if not CharInSet(C, ['a'..'z', '0'..'9', '+', '-', '.']) then
      begin Scheme := 'network'; Break; end;
    Exit(Scheme + '://[redacted]');
  end;
  if StartsText('stalker:', Location) or StartsText('xtream:', Location) or
     StartsText('data:', Location) then Exit('[media reference redacted]');
  // A local filename is useful to its owner; remove controls from diagnostic UI.
  for var I := 1 to Length(Result) do
    if (Result[I] < #32) or (Result[I] = #127) then Result[I] := ' ';
  if Length(Result) > 4096 then Result := Copy(Result, 1, 4096) + '...';
end;

function CompatiblePEImage(const Filename: string): Boolean;
var Input: TFileStream; Header: array[0..63] of Byte;
    Offset: Cardinal; Signature: Cardinal; Machine: Word;
begin
  Result := False;
  Input := nil;
  try
  try
    Input := TFileStream.Create(Filename, fmOpenRead or fmShareDenyWrite);
    if Input.Size < 128 then Exit;
    Input.ReadBuffer(Header, SizeOf(Header));
    if (Header[0] <> $4D) or (Header[1] <> $5A) then Exit;
    Move(Header[$3C], Offset, SizeOf(Offset));
    if (Offset < 64) or (Offset > 1024 * 1024) or (UInt64(Offset) + 6 > UInt64(Input.Size)) then Exit;
    Input.Position := Offset;
    Input.ReadBuffer(Signature, SizeOf(Signature));
    Input.ReadBuffer(Machine, SizeOf(Machine));
    {$IFDEF WIN64}
    Result := (Signature = $00004550) and (Machine = $8664);
    {$ELSE}
    Result := (Signature = $00004550) and (Machine = $014C);
    {$ENDIF}
  except
    Result := False;
  end;
  finally
    Input.Free;
  end;
end;

function ModuleMatchesPath(Module: HMODULE; const Filename: string): Boolean;
var Buffer: array[0..32767] of Char; Count: Cardinal;
begin
  Result := False;
  if Module = 0 then Exit;
  Count := GetModuleFileNameW(Module, @Buffer[0], Length(Buffer));
  if (Count = 0) or (Count >= Cardinal(Length(Buffer))) then Exit;
  Result := SameText(ExpandFileName(string(PChar(@Buffer[0]))), ExpandFileName(Filename));
end;

function ValidateBoundAPI: Boolean;
  function Missing(const Name: string): Boolean;
  begin
    LastLoadError := 'The selected LibVLC 3 runtime is missing a required API: ' + Name;
    Result := False;
  end;
begin
  if not Assigned(libvlc_new) then Exit(Missing('libvlc_new'));
  if not Assigned(libvlc_free) then Exit(Missing('libvlc_free'));
  if not Assigned(libvlc_media_player_is_seekable) then Exit(Missing('libvlc_media_player_is_seekable'));
  if not Assigned(libvlc_media_get_stats) then Exit(Missing('libvlc_media_get_stats'));
  if not Assigned(libvlc_video_set_mouse_input) then Exit(Missing('libvlc_video_set_mouse_input'));
  if not Assigned(libvlc_video_set_key_input) then Exit(Missing('libvlc_video_set_key_input'));
  if not Assigned(libvlc_video_set_callbacks) then Exit(Missing('libvlc_video_set_callbacks'));
  if not Assigned(libvlc_video_set_format_callbacks) then Exit(Missing('libvlc_video_set_format_callbacks'));
  if not Assigned(libvlc_retain) then Exit(Missing('libvlc_retain'));
  if not Assigned(libvlc_release) then Exit(Missing('libvlc_release'));
  if not Assigned(libvlc_get_version) then Exit(Missing('libvlc_get_version'));
  if not Assigned(libvlc_errmsg) then Exit(Missing('libvlc_errmsg'));
  if not Assigned(libvlc_clearerr) then Exit(Missing('libvlc_clearerr'));
  if not Assigned(libvlc_media_new_path) then Exit(Missing('libvlc_media_new_path'));
  if not Assigned(libvlc_media_new_location) then Exit(Missing('libvlc_media_new_location'));
  if not Assigned(libvlc_media_release) then Exit(Missing('libvlc_media_release'));
  if not Assigned(libvlc_media_retain) then Exit(Missing('libvlc_media_retain'));
  if not Assigned(libvlc_media_get_duration) then Exit(Missing('libvlc_media_get_duration'));
  if not Assigned(libvlc_media_parse) then Exit(Missing('libvlc_media_parse'));
  if not Assigned(libvlc_media_parse_with_options) then Exit(Missing('libvlc_media_parse_with_options'));
  if not Assigned(libvlc_media_get_meta) then Exit(Missing('libvlc_media_get_meta'));
  if not Assigned(libvlc_media_add_option) then Exit(Missing('libvlc_media_add_option'));
  if not Assigned(libvlc_media_add_option_flag) then Exit(Missing('libvlc_media_add_option_flag'));
  if not Assigned(libvlc_media_player_new) then Exit(Missing('libvlc_media_player_new'));
  if not Assigned(libvlc_media_player_new_from_media) then Exit(Missing('libvlc_media_player_new_from_media'));
  if not Assigned(libvlc_media_player_release) then Exit(Missing('libvlc_media_player_release'));
  if not Assigned(libvlc_media_player_set_media) then Exit(Missing('libvlc_media_player_set_media'));
  if not Assigned(libvlc_media_player_get_media) then Exit(Missing('libvlc_media_player_get_media'));
  if not Assigned(libvlc_media_player_set_hwnd) then Exit(Missing('libvlc_media_player_set_hwnd'));
  if not Assigned(libvlc_media_player_get_hwnd) then Exit(Missing('libvlc_media_player_get_hwnd'));
  if not Assigned(libvlc_media_player_play) then Exit(Missing('libvlc_media_player_play'));
  if not Assigned(libvlc_media_player_pause) then Exit(Missing('libvlc_media_player_pause'));
  if not Assigned(libvlc_media_player_set_pause) then Exit(Missing('libvlc_media_player_set_pause'));
  if not Assigned(libvlc_media_player_stop) then Exit(Missing('libvlc_media_player_stop'));
  if not Assigned(libvlc_media_player_is_playing) then Exit(Missing('libvlc_media_player_is_playing'));
  if not Assigned(libvlc_media_player_get_state) then Exit(Missing('libvlc_media_player_get_state'));
  if not Assigned(libvlc_media_player_get_length) then Exit(Missing('libvlc_media_player_get_length'));
  if not Assigned(libvlc_media_player_get_time) then Exit(Missing('libvlc_media_player_get_time'));
  if not Assigned(libvlc_media_player_set_time) then Exit(Missing('libvlc_media_player_set_time'));
  if not Assigned(libvlc_media_player_get_position) then Exit(Missing('libvlc_media_player_get_position'));
  if not Assigned(libvlc_media_player_set_position) then Exit(Missing('libvlc_media_player_set_position'));
  if not Assigned(libvlc_media_player_get_rate) then Exit(Missing('libvlc_media_player_get_rate'));
  if not Assigned(libvlc_media_player_set_rate) then Exit(Missing('libvlc_media_player_set_rate'));
  if not Assigned(libvlc_media_player_next_frame) then Exit(Missing('libvlc_media_player_next_frame'));
  if not Assigned(libvlc_media_player_get_fps) then Exit(Missing('libvlc_media_player_get_fps'));
  if not Assigned(libvlc_media_get_mrl) then Exit(Missing('libvlc_media_get_mrl'));
  if not Assigned(libvlc_media_player_add_slave) then Exit(Missing('libvlc_media_player_add_slave'));
  if not Assigned(libvlc_media_player_get_chapter) then Exit(Missing('libvlc_media_player_get_chapter'));
  if not Assigned(libvlc_media_player_get_chapter_count) then Exit(Missing('libvlc_media_player_get_chapter_count'));
  if not Assigned(libvlc_media_player_set_chapter) then Exit(Missing('libvlc_media_player_set_chapter'));
  if not Assigned(libvlc_media_player_next_chapter) then Exit(Missing('libvlc_media_player_next_chapter'));
  if not Assigned(libvlc_media_player_previous_chapter) then Exit(Missing('libvlc_media_player_previous_chapter'));
  if not Assigned(libvlc_media_player_get_title) then Exit(Missing('libvlc_media_player_get_title'));
  if not Assigned(libvlc_media_player_get_title_count) then Exit(Missing('libvlc_media_player_get_title_count'));
  if not Assigned(libvlc_media_player_set_title) then Exit(Missing('libvlc_media_player_set_title'));
  if not Assigned(libvlc_video_get_size) then Exit(Missing('libvlc_video_get_size'));
  if not Assigned(libvlc_video_get_aspect_ratio) then Exit(Missing('libvlc_video_get_aspect_ratio'));
  if not Assigned(libvlc_video_set_aspect_ratio) then Exit(Missing('libvlc_video_set_aspect_ratio'));
  if not Assigned(libvlc_video_get_scale) then Exit(Missing('libvlc_video_get_scale'));
  if not Assigned(libvlc_video_set_scale) then Exit(Missing('libvlc_video_set_scale'));
  if not Assigned(libvlc_video_take_snapshot) then Exit(Missing('libvlc_video_take_snapshot'));
  if not Assigned(libvlc_video_set_deinterlace) then Exit(Missing('libvlc_video_set_deinterlace'));
  if not Assigned(libvlc_video_get_spu_count) then Exit(Missing('libvlc_video_get_spu_count'));
  if not Assigned(libvlc_video_get_spu_description) then Exit(Missing('libvlc_video_get_spu_description'));
  if not Assigned(libvlc_video_get_spu) then Exit(Missing('libvlc_video_get_spu'));
  if not Assigned(libvlc_video_set_spu) then Exit(Missing('libvlc_video_set_spu'));
  if not Assigned(libvlc_video_set_subtitle_file) then Exit(Missing('libvlc_video_set_subtitle_file'));
  if not Assigned(libvlc_video_get_spu_delay) then Exit(Missing('libvlc_video_get_spu_delay'));
  if not Assigned(libvlc_video_set_spu_delay) then Exit(Missing('libvlc_video_set_spu_delay'));
  if not Assigned(libvlc_video_get_adjust_int) then Exit(Missing('libvlc_video_get_adjust_int'));
  if not Assigned(libvlc_video_set_adjust_int) then Exit(Missing('libvlc_video_set_adjust_int'));
  if not Assigned(libvlc_video_get_adjust_float) then Exit(Missing('libvlc_video_get_adjust_float'));
  if not Assigned(libvlc_video_set_adjust_float) then Exit(Missing('libvlc_video_set_adjust_float'));
  if not Assigned(libvlc_video_get_crop_geometry) then Exit(Missing('libvlc_video_get_crop_geometry'));
  if not Assigned(libvlc_video_set_crop_geometry) then Exit(Missing('libvlc_video_set_crop_geometry'));
  if not Assigned(libvlc_audio_get_channel) then Exit(Missing('libvlc_audio_get_channel'));
  if not Assigned(libvlc_audio_set_channel) then Exit(Missing('libvlc_audio_set_channel'));
  if not Assigned(libvlc_audio_output_set) then Exit(Missing('libvlc_audio_output_set'));
  if not Assigned(libvlc_audio_get_volume) then Exit(Missing('libvlc_audio_get_volume'));
  if not Assigned(libvlc_audio_set_volume) then Exit(Missing('libvlc_audio_set_volume'));
  if not Assigned(libvlc_audio_get_mute) then Exit(Missing('libvlc_audio_get_mute'));
  if not Assigned(libvlc_audio_set_mute) then Exit(Missing('libvlc_audio_set_mute'));
  if not Assigned(libvlc_audio_toggle_mute) then Exit(Missing('libvlc_audio_toggle_mute'));
  if not Assigned(libvlc_audio_get_track_count) then Exit(Missing('libvlc_audio_get_track_count'));
  if not Assigned(libvlc_audio_get_track_description) then Exit(Missing('libvlc_audio_get_track_description'));
  if not Assigned(libvlc_audio_get_track) then Exit(Missing('libvlc_audio_get_track'));
  if not Assigned(libvlc_audio_set_track) then Exit(Missing('libvlc_audio_set_track'));
  if not Assigned(libvlc_audio_get_delay) then Exit(Missing('libvlc_audio_get_delay'));
  if not Assigned(libvlc_audio_set_delay) then Exit(Missing('libvlc_audio_set_delay'));
  if not Assigned(libvlc_audio_output_device_enum) then Exit(Missing('libvlc_audio_output_device_enum'));
  if not Assigned(libvlc_audio_output_device_list_release) then Exit(Missing('libvlc_audio_output_device_list_release'));
  if not Assigned(libvlc_audio_output_device_set) then Exit(Missing('libvlc_audio_output_device_set'));
  if not Assigned(libvlc_audio_equalizer_get_preset_count) then Exit(Missing('libvlc_audio_equalizer_get_preset_count'));
  if not Assigned(libvlc_audio_equalizer_get_preset_name) then Exit(Missing('libvlc_audio_equalizer_get_preset_name'));
  if not Assigned(libvlc_audio_equalizer_new_from_preset) then Exit(Missing('libvlc_audio_equalizer_new_from_preset'));
  if not Assigned(libvlc_audio_equalizer_new) then Exit(Missing('libvlc_audio_equalizer_new'));
  if not Assigned(libvlc_audio_equalizer_release) then Exit(Missing('libvlc_audio_equalizer_release'));
  if not Assigned(libvlc_audio_equalizer_get_band_count) then Exit(Missing('libvlc_audio_equalizer_get_band_count'));
  if not Assigned(libvlc_audio_equalizer_get_band_frequency) then Exit(Missing('libvlc_audio_equalizer_get_band_frequency'));
  if not Assigned(libvlc_audio_equalizer_set_preamp) then Exit(Missing('libvlc_audio_equalizer_set_preamp'));
  if not Assigned(libvlc_audio_equalizer_get_preamp) then Exit(Missing('libvlc_audio_equalizer_get_preamp'));
  if not Assigned(libvlc_audio_equalizer_set_amp_at_index) then Exit(Missing('libvlc_audio_equalizer_set_amp_at_index'));
  if not Assigned(libvlc_audio_equalizer_get_amp_at_index) then Exit(Missing('libvlc_audio_equalizer_get_amp_at_index'));
  if not Assigned(libvlc_media_player_set_equalizer) then Exit(Missing('libvlc_media_player_set_equalizer'));
  if not Assigned(libvlc_track_description_list_release) then Exit(Missing('libvlc_track_description_list_release'));
  if not Assigned(libvlc_event_attach) then Exit(Missing('libvlc_event_attach'));
  if not Assigned(libvlc_event_detach) then Exit(Missing('libvlc_event_detach'));
  if not Assigned(libvlc_media_tracks_get) then Exit(Missing('libvlc_media_tracks_get'));
  if not Assigned(libvlc_media_tracks_release) then Exit(Missing('libvlc_media_tracks_release'));
  if not Assigned(libvlc_media_get_codec_description) then Exit(Missing('libvlc_media_get_codec_description'));
  Result := True;
end;

function LoadLibVLC(const ADllPath: string): Boolean;
const SecureSearchFlags = $00000100 or $00000800; // DLL_LOAD_DIR | SYSTEM32
var BaseDir, DllFile, CoreFile: string; Existing: HMODULE; VersionText: PAnsiChar;
begin
  Result := False;
  if BindingsReady and (hLibVLC <> 0) then
  begin
    if (ADllPath <> '') and not SameText(ExcludeTrailingPathDelimiter(ExpandFileName(ADllPath)),
      ExcludeTrailingPathDelimiter(ExtractFilePath(LoadedPath))) then
      LastLoadError := 'A different LibVLC runtime is already active.'
    else Result := True;
    Exit;
  end;
  UnloadLibVLC;
  LastLoadError := '';
  try
  try
    if ADllPath <> '' then BaseDir := ExpandFileName(ADllPath)
    else BaseDir := ExtractFilePath(ParamStr(0));
    BaseDir := IncludeTrailingPathDelimiter(BaseDir);
    DllFile := BaseDir + 'libvlc.dll';
    CoreFile := BaseDir + 'libvlccore.dll';
    if not FileExists(DllFile) or not FileExists(CoreFile) then
    begin LastLoadError := 'The selected directory must contain libvlc.dll and libvlccore.dll.'; Exit; end;
    if not CompatiblePEImage(DllFile) or not CompatiblePEImage(CoreFile) then
    begin LastLoadError := 'LibVLC runtime architecture does not match this application.'; Exit; end;
    // Win7 SP1 requires KB2533623 (or a superseding rollup) for restricted
    // dependency search. Never silently fall back to current-directory/PATH search.
    if GetProcAddress(GetModuleHandle('kernel32.dll'), 'AddDllDirectory') = nil then
    begin LastLoadError := 'Secure DLL loading requires the Windows loader update (KB2533623 on Windows 7).'; Exit; end;
    Existing := GetModuleHandle('libvlccore.dll');
    if (Existing <> 0) and not ModuleMatchesPath(Existing, CoreFile) then
    begin LastLoadError := 'A conflicting libvlccore.dll is already loaded.'; Exit; end;
    Existing := GetModuleHandle('libvlc.dll');
    if (Existing <> 0) and not ModuleMatchesPath(Existing, DllFile) then
    begin LastLoadError := 'A conflicting libvlc.dll is already loaded.'; Exit; end;
    hLibVLCCore := LoadLibraryExW(PWideChar(CoreFile), 0, SecureSearchFlags);
    if hLibVLCCore = 0 then
    begin LastLoadError := Format('The selected libvlccore.dll could not load (Windows error %d).', [GetLastError]); Exit; end;
    hLibVLC := LoadLibraryExW(PWideChar(DllFile), 0, SecureSearchFlags);
    if hLibVLC = 0 then
    begin LastLoadError := Format('The selected libvlc.dll could not load (Windows error %d).', [GetLastError]); Exit; end;
    if not ModuleMatchesPath(hLibVLCCore, CoreFile) or not ModuleMatchesPath(hLibVLC, DllFile) then
    begin LastLoadError := 'The loaded LibVLC modules do not match the selected paths.'; Exit; end;
    @libvlc_media_new_callbacks := GetProc('libvlc_media_new_callbacks');
    @libvlc_new := GetProc('libvlc_new');
    @libvlc_free := GetProc('libvlc_free');
    @libvlc_media_player_is_seekable := GetProc('libvlc_media_player_is_seekable');
    @libvlc_media_get_stats := GetProc('libvlc_media_get_stats');
    @libvlc_video_set_mouse_input := GetProc('libvlc_video_set_mouse_input');
    @libvlc_video_set_key_input := GetProc('libvlc_video_set_key_input');
    @libvlc_video_set_callbacks := GetProc('libvlc_video_set_callbacks');
    @libvlc_video_set_format_callbacks := GetProc('libvlc_video_set_format_callbacks');
    @libvlc_retain := GetProc('libvlc_retain');
    @libvlc_release := GetProc('libvlc_release');
    @libvlc_get_version := GetProc('libvlc_get_version');
    @libvlc_errmsg := GetProc('libvlc_errmsg');
    @libvlc_clearerr := GetProc('libvlc_clearerr');
  
    @libvlc_media_new_path := GetProc('libvlc_media_new_path');
    @libvlc_media_new_location := GetProc('libvlc_media_new_location');
    @libvlc_media_release := GetProc('libvlc_media_release');
    @libvlc_media_retain := GetProc('libvlc_media_retain');
    @libvlc_media_get_duration := GetProc('libvlc_media_get_duration');
    @libvlc_media_parse := GetProc('libvlc_media_parse');
    @libvlc_media_parse_with_options := GetProc('libvlc_media_parse_with_options');
    @libvlc_media_get_meta := GetProc('libvlc_media_get_meta');
    @libvlc_media_set_meta := GetProc('libvlc_media_set_meta');
    @libvlc_media_save_meta := GetProc('libvlc_media_save_meta');
    @libvlc_media_add_option := GetProc('libvlc_media_add_option');
    @libvlc_media_add_option_flag := GetProc('libvlc_media_add_option_flag');
  
    @libvlc_media_player_new := GetProc('libvlc_media_player_new');
    @libvlc_media_player_new_from_media := GetProc('libvlc_media_player_new_from_media');
    @libvlc_media_player_release := GetProc('libvlc_media_player_release');
    @libvlc_media_player_set_media := GetProc('libvlc_media_player_set_media');
    @libvlc_media_player_get_media := GetProc('libvlc_media_player_get_media');
    @libvlc_media_player_set_hwnd := GetProc('libvlc_media_player_set_hwnd');
    @libvlc_media_player_get_hwnd := GetProc('libvlc_media_player_get_hwnd');
    @libvlc_media_player_play := GetProc('libvlc_media_player_play');
    @libvlc_media_player_pause := GetProc('libvlc_media_player_pause');
    @libvlc_media_player_set_pause := GetProc('libvlc_media_player_set_pause');
    @libvlc_media_player_stop := GetProc('libvlc_media_player_stop');
    @libvlc_media_player_is_playing := GetProc('libvlc_media_player_is_playing');
    @libvlc_media_player_get_state := GetProc('libvlc_media_player_get_state');
    @libvlc_media_player_get_length := GetProc('libvlc_media_player_get_length');
    @libvlc_media_player_get_time := GetProc('libvlc_media_player_get_time');
    @libvlc_media_player_set_time := GetProc('libvlc_media_player_set_time');
    @libvlc_media_player_get_position := GetProc('libvlc_media_player_get_position');
    @libvlc_media_player_set_position := GetProc('libvlc_media_player_set_position');
    @libvlc_media_player_get_rate := GetProc('libvlc_media_player_get_rate');
    @libvlc_media_player_set_rate := GetProc('libvlc_media_player_set_rate');
    @libvlc_media_player_next_frame := GetProc('libvlc_media_player_next_frame');
    @libvlc_media_player_get_fps := GetProc('libvlc_media_player_get_fps');
    @libvlc_media_get_mrl := GetProc('libvlc_media_get_mrl');
    @libvlc_media_player_add_slave := GetProc('libvlc_media_player_add_slave');
    @libvlc_media_player_get_chapter := GetProc('libvlc_media_player_get_chapter');
    @libvlc_media_player_get_chapter_count := GetProc('libvlc_media_player_get_chapter_count');
    @libvlc_media_player_set_chapter := GetProc('libvlc_media_player_set_chapter');
    @libvlc_media_player_next_chapter := GetProc('libvlc_media_player_next_chapter');
    @libvlc_media_player_previous_chapter := GetProc('libvlc_media_player_previous_chapter');
    @libvlc_media_player_get_title := GetProc('libvlc_media_player_get_title');
    @libvlc_media_player_get_title_count := GetProc('libvlc_media_player_get_title_count');
    @libvlc_media_player_set_title := GetProc('libvlc_media_player_set_title');
    @libvlc_media_player_get_full_chapter_descriptions := GetProc('libvlc_media_player_get_full_chapter_descriptions');
    @libvlc_chapter_descriptions_release := GetProc('libvlc_chapter_descriptions_release');
    @libvlc_media_player_navigate := GetProc('libvlc_media_player_navigate');
  
    @libvlc_video_get_track := GetProc('libvlc_video_get_track');
    @libvlc_video_get_size := GetProc('libvlc_video_get_size');
    @libvlc_video_get_aspect_ratio := GetProc('libvlc_video_get_aspect_ratio');
    @libvlc_video_set_aspect_ratio := GetProc('libvlc_video_set_aspect_ratio');
    @libvlc_video_get_scale := GetProc('libvlc_video_get_scale');
    @libvlc_video_set_scale := GetProc('libvlc_video_set_scale');
    @libvlc_video_take_snapshot := GetProc('libvlc_video_take_snapshot');
    @libvlc_video_set_deinterlace := GetProc('libvlc_video_set_deinterlace');
    @libvlc_video_get_spu_count := GetProc('libvlc_video_get_spu_count');
    @libvlc_video_get_spu_description := GetProc('libvlc_video_get_spu_description');
    @libvlc_video_get_spu := GetProc('libvlc_video_get_spu');
    @libvlc_video_set_spu := GetProc('libvlc_video_set_spu');
    @libvlc_video_set_subtitle_file := GetProc('libvlc_video_set_subtitle_file');
    @libvlc_video_get_spu_delay := GetProc('libvlc_video_get_spu_delay');
    @libvlc_video_set_spu_delay := GetProc('libvlc_video_set_spu_delay');
  
    @libvlc_video_get_adjust_int := GetProc('libvlc_video_get_adjust_int');
    @libvlc_video_set_adjust_int := GetProc('libvlc_video_set_adjust_int');
    @libvlc_video_get_adjust_float := GetProc('libvlc_video_get_adjust_float');
    @libvlc_video_set_adjust_float := GetProc('libvlc_video_set_adjust_float');
    @libvlc_video_get_crop_geometry := GetProc('libvlc_video_get_crop_geometry');
    @libvlc_video_set_crop_geometry := GetProc('libvlc_video_set_crop_geometry');
  
    @libvlc_audio_get_channel := GetProc('libvlc_audio_get_channel');
    @libvlc_audio_set_channel := GetProc('libvlc_audio_set_channel');
    @libvlc_audio_output_set := GetProc('libvlc_audio_output_set');
  
    @libvlc_audio_get_volume := GetProc('libvlc_audio_get_volume');
    @libvlc_audio_set_volume := GetProc('libvlc_audio_set_volume');
    @libvlc_audio_get_mute := GetProc('libvlc_audio_get_mute');
    @libvlc_audio_set_mute := GetProc('libvlc_audio_set_mute');
    @libvlc_audio_toggle_mute := GetProc('libvlc_audio_toggle_mute');
    @libvlc_audio_get_track_count := GetProc('libvlc_audio_get_track_count');
    @libvlc_audio_get_track_description := GetProc('libvlc_audio_get_track_description');
    @libvlc_audio_get_track := GetProc('libvlc_audio_get_track');
    @libvlc_audio_set_track := GetProc('libvlc_audio_set_track');
    @libvlc_audio_get_delay := GetProc('libvlc_audio_get_delay');
    @libvlc_audio_set_delay := GetProc('libvlc_audio_set_delay');
    @libvlc_audio_output_device_enum := GetProc('libvlc_audio_output_device_enum');
    @libvlc_audio_output_device_list_release := GetProc('libvlc_audio_output_device_list_release');
    @libvlc_audio_output_device_set := GetProc('libvlc_audio_output_device_set');
  @libvlc_audio_output_device_get := GetProc('libvlc_audio_output_device_get');
  
    @libvlc_audio_equalizer_get_preset_count := GetProc('libvlc_audio_equalizer_get_preset_count');
    @libvlc_audio_equalizer_get_preset_name := GetProc('libvlc_audio_equalizer_get_preset_name');
    @libvlc_audio_equalizer_new_from_preset := GetProc('libvlc_audio_equalizer_new_from_preset');
    @libvlc_audio_equalizer_new := GetProc('libvlc_audio_equalizer_new');
    @libvlc_audio_equalizer_release := GetProc('libvlc_audio_equalizer_release');
    @libvlc_audio_equalizer_get_band_count := GetProc('libvlc_audio_equalizer_get_band_count');
    @libvlc_audio_equalizer_get_band_frequency := GetProc('libvlc_audio_equalizer_get_band_frequency');
    @libvlc_audio_equalizer_set_preamp := GetProc('libvlc_audio_equalizer_set_preamp');
    @libvlc_audio_equalizer_get_preamp := GetProc('libvlc_audio_equalizer_get_preamp');
    @libvlc_audio_equalizer_set_amp_at_index := GetProc('libvlc_audio_equalizer_set_amp_at_index');
    @libvlc_audio_equalizer_get_amp_at_index := GetProc('libvlc_audio_equalizer_get_amp_at_index');
    @libvlc_media_player_set_equalizer := GetProc('libvlc_media_player_set_equalizer');
  
    @libvlc_track_description_list_release := GetProc('libvlc_track_description_list_release');
  
    @libvlc_renderer_discoverer_new := GetProc('libvlc_renderer_discoverer_new');
    @libvlc_renderer_discoverer_release := GetProc('libvlc_renderer_discoverer_release');
    @libvlc_renderer_discoverer_start := GetProc('libvlc_renderer_discoverer_start');
    @libvlc_renderer_discoverer_stop := GetProc('libvlc_renderer_discoverer_stop');
    @libvlc_renderer_discoverer_event_manager := GetProc('libvlc_renderer_discoverer_event_manager');
    @libvlc_renderer_item_name := GetProc('libvlc_renderer_item_name');
    @libvlc_renderer_item_type := GetProc('libvlc_renderer_item_type');
    @libvlc_renderer_item_hold := GetProc('libvlc_renderer_item_hold');
    @libvlc_renderer_item_release := GetProc('libvlc_renderer_item_release');
    @libvlc_media_player_set_renderer := GetProc('libvlc_media_player_set_renderer');
    @libvlc_event_attach := GetProc('libvlc_event_attach');
    @libvlc_event_detach := GetProc('libvlc_event_detach');
    @libvlc_media_tracks_get := GetProc('libvlc_media_tracks_get');
    @libvlc_media_tracks_release := GetProc('libvlc_media_tracks_release');
    @libvlc_media_get_codec_description := GetProc('libvlc_media_get_codec_description');
  
    @libvlc_media_slaves_add := GetProc('libvlc_media_slaves_add');
    if not ValidateBoundAPI then Exit;
    VersionText := libvlc_get_version();
    if VersionText = nil then
    begin LastLoadError := 'The selected LibVLC returned no version.'; Exit; end;
    LoadedVersion := UTF8ToString(VersionText);
    if not LibVLCVersionSupported(LoadedVersion) then
    begin LastLoadError := 'This application requires the LibVLC 3 ABI; the selected runtime is incompatible.'; Exit; end;
    // libvlccore export; the LibVLC 3 ABI above guarantees the player is a vlc_object_t.
    @VarSetChecked := GetProcAddress(hLibVLCCore, 'var_SetChecked');
    Capabilities.AudioDeviceObservation := Assigned(libvlc_audio_output_device_get);
    Capabilities.PreparedSlaves := Assigned(libvlc_media_slaves_add);
    Capabilities.CustomMediaInput := Assigned(libvlc_media_new_callbacks);
    Capabilities.RendererDiscovery := Assigned(libvlc_renderer_discoverer_new) and
      Assigned(libvlc_renderer_discoverer_release) and Assigned(libvlc_renderer_discoverer_start) and
      Assigned(libvlc_renderer_discoverer_stop) and Assigned(libvlc_renderer_discoverer_event_manager) and
      Assigned(libvlc_renderer_item_name) and Assigned(libvlc_renderer_item_type) and
      Assigned(libvlc_renderer_item_hold) and Assigned(libvlc_renderer_item_release) and
      Assigned(libvlc_media_player_set_renderer);
    if not Capabilities.RendererDiscovery then
    begin
      @libvlc_renderer_discoverer_new := nil;
      @libvlc_renderer_discoverer_release := nil;
      @libvlc_renderer_discoverer_start := nil;
      @libvlc_renderer_discoverer_stop := nil;
      @libvlc_renderer_discoverer_event_manager := nil;
      @libvlc_renderer_item_name := nil;
      @libvlc_renderer_item_type := nil;
      @libvlc_renderer_item_hold := nil;
      @libvlc_renderer_item_release := nil;
      @libvlc_media_player_set_renderer := nil;
    end;
    LoadedPath := DllFile;
    BindingsReady := True;
    Result := True;
  except
    LastLoadError := 'The selected LibVLC runtime could not be initialized.';
  end;
  finally
    if not Result then UnloadLibVLC;
  end;
end;


procedure UnloadLibVLC;
begin
  // Call only after all players, preview decoders and instances are released.
  ClearBindings;
  if hLibVLC<>0 then begin FreeLibrary(hLibVLC); hLibVLC:=0; end;
  if hLibVLCCore<>0 then begin FreeLibrary(hLibVLCCore); hLibVLCCore:=0; end;
  LoadedPath := ''; LoadedVersion := '';
end;

function IsLibVLCLoaded: Boolean;
begin
  Result := BindingsReady and (hLibVLC <> 0) and Assigned(libvlc_new);
end;

function GetModuleHandleExW(Flags: DWORD; Address: PWideChar; out Module: HMODULE): BOOL; stdcall; external 'kernel32.dll';

function PinLibVLCModule: HMODULE;
begin
  Result := 0;
  // Increment the loader reference for the already loaded, exact module. This
  // never searches PATH or loads a different DLL with the same base filename.
  if hLibVLC <> 0 then
    if not GetModuleHandleExW($00000004 {FROM_ADDRESS}, PChar(hLibVLC), Result) then Result := 0;
end;

function LibVLCMetadataText(Media: Plibvlc_media_t; Meta: Integer): string;
begin
  Result := '';
  if (Media = nil) or not Assigned(libvlc_media_get_meta) or not Assigned(libvlc_free) then Exit;
  var Text := libvlc_media_get_meta(Media, Meta);
  if Text = nil then Exit;
  try Result := UTF8ToString(Text); finally libvlc_free(Text); end;
end;

function TryGetLibVLCAudioDevice(Player: Plibvlc_media_player_t; out DeviceID: string): Boolean;
var Value: PAnsiChar; Bytes: UTF8String; N: Integer;
begin
  DeviceID := ''; Result := False;
  if (Player = nil) or not Assigned(libvlc_audio_output_device_get) or
    not Assigned(libvlc_free) then Exit;
  Value := libvlc_audio_output_device_get(Player);
  if Value = nil then Exit;
  try
    N := 0;
    while (N < 4096) and (Value[N] <> #0) do Inc(N);
    if (N = 0) or (N >= 4096) then Exit;
    SetString(Bytes, Value, N);
    DeviceID := UTF8ToString(Bytes);
    Result := True;
  finally libvlc_free(Value); end;
end;

initialization

finalization
  UnloadLibVLC;

end.
