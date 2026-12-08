unit MediaNativeApi;

{$ALIGN 8}

interface

uses Winapi.Windows, System.SysUtils;

type
  TNativeAudioInfo = record
    Size, Rate, Channels, CapacityFrames, FadeFrames, FormatBits, ChannelMask: Cardinal;
  end;
  TNativeAudioSnapshot = record
    Size, ActiveSlot: Cardinal;
    Generation: array[0..1] of Cardinal;
    Queued, Transitions: Cardinal;
    PositionFrames, RenderedFrames, UnderrunFrames: UInt64;
    Buffered, Ended: array[0..1] of Cardinal;
    Finished, ErrorCode: Cardinal;
  end;
  TNativeDecoderProbe = record
    Size, Codec, Bits, Width, Height, Supported, ConfigurationCount: Cardinal;
    ResultCode: Integer;
    FeatureLevel, VendorID, DeviceID: Cardinal;
    Adapter: array[0..127] of WideChar;
  end;
  TNativeSmtcUpdate = record
    Size, State, CanSeek, CanNext, CanPrevious: Cardinal;
    PositionMS, DurationMS: Int64;
    Title, Artist, Album, Artwork: PWideChar;
  end;
  TNativeSmtcCommand = record
    Size, Command: Cardinal;
    Value: Int64;
  end;
  TMediaNativeAPI = record
    ABI: function: Cardinal; cdecl;
    StructureSize: function(Structure: Cardinal): Cardinal; cdecl;
    AudioOpen: function(Endpoint: PWideChar; FadeMS: Cardinal;
      var Info: TNativeAudioInfo; out Error: Integer): Pointer; cdecl;
    AudioPump: function(Audio: Pointer; TimeoutMS: Cardinal): Integer; cdecl;
    AudioClose: procedure(Audio: Pointer); cdecl;
    AudioPrepare: function(Audio: Pointer; Slot, Generation: Cardinal): Cardinal; cdecl;
    AudioPush: function(Audio: Pointer; Slot, Generation: Cardinal;
      Samples: Pointer; Frames: Cardinal): Cardinal; cdecl;
    AudioEnd: procedure(Audio: Pointer; Slot, Generation: Cardinal); cdecl;
    AudioPause: procedure(Audio: Pointer; Paused: Cardinal); cdecl;
    AudioVolume: procedure(Audio: Pointer; Gain: Single); cdecl;
    AudioSnapshot: function(Audio: Pointer; var Value: TNativeAudioSnapshot): Cardinal; cdecl;
    DecoderProbe: function(var Probe: TNativeDecoderProbe): Integer; cdecl;
    SmtcOpen: function(Window: NativeUInt; out Error: Integer): Pointer; cdecl;
    SmtcUpdate: function(Smtc, Update: Pointer): Integer; cdecl;
    SmtcPoll: function(Smtc: Pointer; var Command: TNativeSmtcCommand): Cardinal; cdecl;
    SmtcClose: procedure(Smtc: Pointer); cdecl;
  end;

// Worker only: hashes the optional local helper before loading. It is pinned in
// process once loaded, so an in-flight WinRT delegate cannot call unloaded code.
function TryLoadMediaNative(out API: TMediaNativeAPI; out ErrorText: string): Boolean;
function VerifyNativeComponent(const Filename, ExpectedHash: string;
  out ErrorText: string): Boolean;
function DecoderHostExpectedSHA256: string;

implementation

uses System.Classes, System.Hash, PlayerPaths;

{$I NativeComponentPins.inc}

var Guard: TObject; Loaded: HMODULE; LoadedAPI: TMediaNativeAPI;

function GetModuleHandleExW(Flags: DWORD; Address: PWideChar; out Module: HMODULE): BOOL; stdcall; external 'kernel32.dll';

function DecoderHostExpectedSHA256: string;
begin Result:=DecoderHostSHA256; end;

function VerifyNativeComponent(const Filename,ExpectedHash:string;out ErrorText:string):Boolean;
var Stream:TFileStream; Offset:Integer; Signature:Cardinal; Machine:Word;
begin
  Result:=False;ErrorText:='native_component_missing';
  if (Length(ExpectedHash)<>64) or not FileExists(Filename) then Exit;
  try
    Stream:=TFileStream.Create(Filename,fmOpenRead or fmShareDenyWrite);
    try
      if (Stream.Size<256) or (Stream.Size>32*1024*1024) then Exit;
      Stream.Position:=$3c;Stream.ReadBuffer(Offset,SizeOf(Offset));
      if (Offset<64) or (Offset>Stream.Size-24) then Exit;
      Stream.Position:=Offset;Stream.ReadBuffer(Signature,4);Stream.ReadBuffer(Machine,2);
      if (Signature<>$4550) or (Machine<>{$IFDEF WIN64}$8664{$ELSE}$014c{$ENDIF}) then
      begin ErrorText:='native_component_architecture';Exit;end;
      Stream.Position:=0;
      if not SameText(THashSHA2.GetHashString(Stream,THashSHA2.TSHA2Version.SHA256),ExpectedHash) then
      begin ErrorText:='native_component_hash';Exit;end;
      ErrorText:='';Result:=True;
    finally Stream.Free;end;
  except ErrorText:='native_component_read';end;
end;

function TryLoadMediaNative(out API:TMediaNativeAPI;out ErrorText:string):Boolean;
var Path:string; Pin:HMODULE;
  function Address(const Name:AnsiString):Pointer;
  begin Result:=GetProcAddress(Loaded,PAnsiChar(Name));if Result=nil then raise Exception.Create('native_component_abi');end;
begin
  API:=Default(TMediaNativeAPI);ErrorText:='';Result:=False;
  TMonitor.Enter(Guard);
  try
    if Loaded=0 then
    begin
      Path:=BundledPath('runtime\native\MediaNative.dll');
      if not VerifyNativeComponent(Path,MediaNativeSHA256,ErrorText) then Exit;
      Loaded:=LoadLibraryEx(PChar(Path),0,$00000100 or $00000800); // DLL_LOAD_DIR | SYSTEM32
      if Loaded=0 then begin ErrorText:='native_component_load';Exit;end;
      try
        @LoadedAPI.ABI:=Address('mn_abi');
        if LoadedAPI.ABI()<>($10000 or SizeOf(Pointer)) then raise Exception.Create('native_component_abi');
        @LoadedAPI.StructureSize:=Address('mn_sizeof');
        if (LoadedAPI.StructureSize(1)<>SizeOf(TNativeAudioInfo)) or
          (LoadedAPI.StructureSize(2)<>SizeOf(TNativeAudioSnapshot)) or
          (LoadedAPI.StructureSize(3)<>SizeOf(TNativeDecoderProbe)) or
          (LoadedAPI.StructureSize(4)<>SizeOf(TNativeSmtcUpdate)) or
          (LoadedAPI.StructureSize(5)<>SizeOf(TNativeSmtcCommand)) then raise Exception.Create('native_component_layout');
        @LoadedAPI.AudioOpen:=Address('mn_audio_open');@LoadedAPI.AudioPump:=Address('mn_audio_pump');
        @LoadedAPI.AudioClose:=Address('mn_audio_close');@LoadedAPI.AudioPrepare:=Address('mn_audio_prepare');
        @LoadedAPI.AudioPush:=Address('mn_audio_push');@LoadedAPI.AudioEnd:=Address('mn_audio_end');
        @LoadedAPI.AudioPause:=Address('mn_audio_pause');@LoadedAPI.AudioVolume:=Address('mn_audio_volume');
        @LoadedAPI.AudioSnapshot:=Address('mn_audio_snapshot');@LoadedAPI.DecoderProbe:=Address('mn_decoder_probe');
        @LoadedAPI.SmtcOpen:=Address('mn_smtc_open');@LoadedAPI.SmtcUpdate:=Address('mn_smtc_update');
        @LoadedAPI.SmtcPoll:=Address('mn_smtc_poll');@LoadedAPI.SmtcClose:=Address('mn_smtc_close');
        if not GetModuleHandleExW($5,PWideChar(Loaded),Pin) then raise Exception.Create('native_component_pin');
      except
        FreeLibrary(Loaded);Loaded:=0;LoadedAPI:=Default(TMediaNativeAPI);
        ErrorText:='native_component_abi';Exit;
      end;
    end;
    API:=LoadedAPI;Result:=True;
  finally TMonitor.Exit(Guard);end;
end;

initialization
  Guard:=TObject.Create;
finalization
  // Deliberately no FreeLibrary: owned workers and platform delegates may be
  // destroyed by other units. OS releases the pinned module at process exit.
  Guard.Free;
end.
