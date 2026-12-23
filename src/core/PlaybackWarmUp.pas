unit PlaybackWarmUp;

// On a slow or busy machine most of the wait for the first picture is Windows
// reading (and scanning) the decoder and display driver files one after the
// other, only once a film is chosen. This loads them as soon as the player
// starts, beside the interface; playback then finds them in memory.
// Everything here is optional: a missing file is skipped, nothing is reported.

interface

uses System.SysUtils;

// Folder holds libvlc.dll. OnEngineReady runs on the worker once the files
// needed to create the engine are in memory.
procedure StartPlaybackWarmUp(const Folder, Plugins: string; const OnEngineReady: TProc);
// Playback has begun: the engine loads what it needs in its own order, and more
// loading here would only stand in its way.
procedure YieldPlaybackWarmUp;
procedure StopPlaybackWarmUp;
// VLCModern.exe /precheck: Windows checks a program and its files the first time
// they are used, for seconds. Setup runs this so that the wait is over before
// the viewer opens the player. Shows nothing, changes nothing, then ends.
function RunPrecheckCommand: Boolean;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.IOUtils, Winapi.D3DCommon, Winapi.D3D11;

type
  // Only the profile count is called; the methods before it keep their place.
  IVideoDevice = interface(IUnknown)
    ['{10EC4D5B-975A-4689-B9E4-D0AAC30FE333}']
    procedure M1; stdcall; procedure M2; stdcall; procedure M3; stdcall; procedure M4; stdcall;
    procedure M5; stdcall; procedure M6; stdcall; procedure M7; stdcall; procedure M8; stdcall;
    function GetVideoDecoderProfileCount: UINT; stdcall;
  end;
  TWarmThread = class(TThread)
  private
    FWork: TProc;
  protected
    procedure Execute; override;
  public
    constructor Create(const Work: TProc);
  end;

const
  // In the order playback asks for them.
  EngineFiles: array[0..2] of string = ('logger\libconsole_logger', 'keystore\libmemory_keystore',
    'audio_output\libmmdevice');
  PlaybackFiles: array[0..55] of string = ('codec\libavcodec', 'access\libfilesystem', 'demux\libmp4',
    'video_output\libdirect3d11', 'demux\libmkv',
    'codec\libd3d11va', 'access\liblibbluray', 'access\libdvdnav', 'access\libvdr',
    'stream_filter\libprefetch', 'stream_filter\libcache_read', 'stream_filter\libskiptags',
    'stream_filter\libinflate', 'stream_filter\libhds', 'stream_filter\libadf', 'demux\libplaylist',
    'lua\liblua', 'stream_extractor\libarchive', 'stream_filter\librecord', 'codec\libdav1d',
    'codec\libpng', 'codec\libcdg', 'codec\libjpeg', 'codec\libaom', 'codec\libtheora', 'codec\libspdif',
    'codec\libaraw', 'codec\libspeex', 'codec\libaes3', 'codec\libvorbis', 'codec\libopus', 'codec\libmpg123',
    'codec\libfaad', 'audio_output\libwasapi', 'text_renderer\libfreetype', 'video_chroma\libi420_yuy2_sse2',
    'video_chroma\libi420_nv12', 'video_chroma\libswscale', 'video_chroma\libi422_yuy2_sse2',
    'video_chroma\libi420_rgb_sse2', 'video_chroma\libi420_rgb', 'video_chroma\libchain',
    'video_chroma\librv32', 'video_chroma\libi420_10_p010', 'd3d11\libdirect3d11_filters',
    'd3d9\libdirect3d9_filters', 'video_filter\libscale', 'video_output\libdrawable',
    'video_output\libwinhibit', 'video_output\libvmem', 'audio_mixer\libfloat_mixer',
    'audio_filter\libscaletempo', 'audio_filter\libsamplerate', 'meta_engine\libtaglib',
    'video_chroma\libyuvp', 'stream_filter\libcache_block');

var
  Threads: array[0..4] of TWarmThread;
  NextCheck: Integer = -1;
  Stopping: TEvent;
  Yielding: Boolean;

constructor TWarmThread.Create(const Work: TProc);
begin
  FWork := Work;
  inherited Create(False);
end;

procedure TWarmThread.Execute;
begin
  try FWork(); except end; // an optimisation only
end;

function Stopped: Boolean;
begin
  Result := Stopping.WaitFor(0) = wrSignaled;
end;

// The antivirus check of a file runs when it is first mapped, and may take
// longer than everything else. Several files are checked at once here, outside
// LoadLibrary, which would hold up every other thread's loading meanwhile.
procedure Check(const FileName: string);
begin
  var Handle := CreateFile(PChar(FileName), GENERIC_READ or GENERIC_EXECUTE, FILE_SHARE_READ or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, 0, 0);
  if Handle = INVALID_HANDLE_VALUE then Exit;
  var Mapping := CreateFileMapping(Handle, nil, PAGE_READONLY or SEC_IMAGE, 0, 0, nil);
  if Mapping <> 0 then CloseHandle(Mapping);
  CloseHandle(Handle);
end;

// The reference is kept: the engine needs the file for the whole session.
procedure Load(const FileName: string);
const SecureSearchFlags = $00000100 or $00000800; // DLL_LOAD_DIR | SYSTEM32
begin
  if not Stopped and FileExists(FileName) then LoadLibraryEx(PChar(FileName), 0, SecureSearchFlags);
end;

procedure YieldPlaybackWarmUp;
begin
  Yielding := True;
end;

procedure WarmDisplayDriver;
type
  TCreateDevice = function(Adapter: Pointer; DriverType: D3D_DRIVER_TYPE; Software: HMODULE; Flags: UINT;
    Levels: Pointer; LevelCount, SDKVersion: UINT; out Device: ID3D11Device; Level: Pointer;
    out Context: ID3D11DeviceContext): HRESULT; stdcall;
var CreateDevice: TCreateDevice; Device: ID3D11Device; Context: ID3D11DeviceContext; Video: IVideoDevice;
begin
  @CreateDevice := GetProcAddress(LoadLibrary('d3d11.dll'), 'D3D11CreateDevice');
  if not Assigned(CreateDevice) or Stopped then Exit;
  if Failed(CreateDevice(nil, D3D_DRIVER_TYPE_HARDWARE, 0, $800 {video support}, nil, 0,
    D3D11_SDK_VERSION, Device, nil, Context)) then Exit;
  if not Stopped and Succeeded(Device.QueryInterface(IVideoDevice, Video)) then Video.GetVideoDecoderProfileCount;
  if not Stopped then LoadLibrary('D3DCOMPILER_47.dll');
  // The driver files stay loaded while a device exists: long enough to choose
  // a film, without holding graphics memory in a player left idle.
  Stopping.WaitFor(120000);
end;

procedure StartChecks(const Plugins: string);
begin
  for var I := 2 to High(Threads) do
    Threads[I] := TWarmThread.Create(
      procedure
      begin
        while not Stopped do
        begin
          var Index := TInterlocked.Increment(NextCheck);
          if Index <= High(EngineFiles) then Check(TPath.Combine(Plugins, EngineFiles[Index] + '_plugin.dll'))
          else if Index - Length(EngineFiles) <= High(PlaybackFiles) then
            Check(TPath.Combine(Plugins, PlaybackFiles[Index - Length(EngineFiles)] + '_plugin.dll'))
          else Break;
        end;
      end);
end;

function RunPrecheckCommand: Boolean;
begin
  Result := (ParamCount = 1) and SameText(ParamStr(1), '/precheck');
  if not Result then Exit;
  var Base := ExtractFilePath(ParamStr(0));
  StartChecks(TPath.Combine(Base, 'plugins'));
  for var Name in ['libvlccore.dll', 'libvlc.dll', 'runtime\native\MediaNative.dll'] do Check(TPath.Combine(Base, Name));
  for var I := 2 to High(Threads) do if Threads[I] <> nil then Threads[I].WaitFor;
end;

procedure StartPlaybackWarmUp(const Folder, Plugins: string; const OnEngineReady: TProc);
begin
  if (Threads[0] <> nil) or Stopped then Exit;
  StartChecks(Plugins);
  Threads[1] := TWarmThread.Create(procedure begin WarmDisplayDriver; end);
  Threads[0] := TWarmThread.Create(
    procedure
    begin
      var Base := Folder;
      if Base = '' then Base := ExtractFilePath(ParamStr(0));
      Load(TPath.Combine(Base, 'libvlccore.dll'));
      Load(TPath.Combine(Base, 'libvlc.dll'));
      for var Name in EngineFiles do Load(TPath.Combine(Plugins, Name + '_plugin.dll'));
      if not Stopped and Assigned(OnEngineReady) then OnEngineReady();
      for var Name in PlaybackFiles do
        if not Yielding then Load(TPath.Combine(Plugins, Name + '_plugin.dll'));
    end);
end;

procedure StopPlaybackWarmUp;
begin
  Stopping.SetEvent;
  for var I := Low(Threads) to High(Threads) do FreeAndNil(Threads[I]);
end;

initialization
  Stopping := TEvent.Create(nil, True, False, '');
finalization
  StopPlaybackWarmUp;
  Stopping.Free;
end.
