unit DecoderHostClient;

interface

uses Winapi.Windows, System.SysUtils;

type
  TDecoderHostOpen = record
    Source, UserAgent, Referrer, AudioSlave, OutputDevice: string;
    StartMS: Int64;
    Passthrough: Boolean;
  end;
  TDecoderHostTrack = record
    Kind: Cardinal; // 0 audio, 1 subtitle
    ID: Integer;
    Name: string;
  end;
  TDecoderHostSnapshot = record
    Ready, Exited, Crashed, Muted, Seekable: Boolean;
    State, Volume, AudioTrack, SubtitleTrack: Integer; // LibVLC state 0..7
    TimeMS, LengthMS: Int64;
    Rate: Single;
    Capabilities, ProcessID: Cardinal;
    Tracks: TArray<TDecoderHostTrack>;
    ErrorCode: string;
  end;
  IDecoderHost = interface
    ['{C266A9ED-9CF2-4CB8-967B-C92374741424}']
    function Open(const Value: TDecoderHostOpen): Boolean;
    procedure Pause(Value: Boolean);
    procedure Seek(TimeMS: Int64);
    procedure SetVolume(Value: Integer);
    procedure SetMute(Value: Boolean);
    procedure SetRate(Value: Single);
    procedure SelectAudioTrack(ID: Integer);
    procedure SelectSubtitleTrack(ID: Integer);
    function AddSubtitle(const Filename: string): Boolean;
    procedure Stop;
    procedure Cancel;
    function Snapshot: TDecoderHostSnapshot;
  end;

// One contained child decoder, local IPC, explicit supported profile. The
// caller routes transport/state here while ordinary LibVLC is stopped. No
// fake libvlc_media_player_t is exposed. Effects/cast/slave/passthrough excluded.
function StartDecoderHost(const RuntimeDirectory: string; Window: HWND;
  out Host: IDecoderHost; out ErrorText: string): Boolean;

implementation

uses System.Classes, System.Math, System.SyncObjs, System.Generics.Collections,
  System.NetEncoding, MediaNativeApi, OwnedWorkerLifetime, PlatformProcess, PlayerPaths;

const HostMagic=$564C4348; MaximumHostPayload=65536;

type
  THostHeader=packed record Magic:Cardinal;Version,Operation:Word;Bytes,Sequence:Cardinal;end;
  THostState=packed record
    State:Integer;TimeMS,LengthMS:Int64;Rate:Single;Volume:Integer;Muted,Seekable:Cardinal;
    AudioTrack,SubtitleTrack:Integer;AudioCount,SubtitleCount:Cardinal;LastError:Integer;
  end;
  THostStartup=record Info:TStartupInfoW;Attributes:Pointer;end;
  THostBasicLimit=record
    ProcessTime,JobTime:Int64;Flags:Cardinal;MinimumWorkingSet,MaximumWorkingSet:NativeUInt;
    Processes:Cardinal;Affinity:NativeUInt;Priority,Scheduling:Cardinal;
  end;
  THostJobIO=record ReadOps,WriteOps,OtherOps,ReadBytes,WriteBytes,OtherBytes:UInt64;end;
  THostJobLimits=record Basic:THostBasicLimit;IO:THostJobIO;ProcessMemory,JobMemory,PeakProcessMemory,PeakJobMemory:NativeUInt;end;
  TDecoderHost=class(TInterfacedObject,IDecoderHost)
  private
    FGuard:TObject;FStop:TEvent;FQueue:TQueue<TBytes>;FValue:TDecoderHostSnapshot;
    FRuntime:string;FWindow:HWND;FSequence:Cardinal;
    procedure Execute;
    procedure Fail(const Code:string);
    function Enqueue(Operation:Word;const Payload:TBytes):Boolean;
    procedure SendInteger(Operation:Word;Value:Integer);
    procedure Receive(const Header:THostHeader;const Data:TBytes);
  public
    constructor Create(const Runtime:string;Window:HWND);
    destructor Destroy;override;
    procedure Start;
    function Open(const Value:TDecoderHostOpen):Boolean;
    procedure Pause(Value:Boolean);
    procedure Seek(TimeMS:Int64);
    procedure SetVolume(Value:Integer);
    procedure SetMute(Value:Boolean);
    procedure SetRate(Value:Single);
    procedure SelectAudioTrack(ID:Integer);
    procedure SelectSubtitleTrack(ID:Integer);
    function AddSubtitle(const Filename:string):Boolean;
    procedure Stop;
    procedure Cancel;
    function Snapshot:TDecoderHostSnapshot;
  end;

function HostInitAttributes(List:Pointer;Count,Flags:DWORD;var Bytes:NativeUInt):BOOL;stdcall;external kernel32 name 'InitializeProcThreadAttributeList';
function HostSetAttribute(List:Pointer;Flags:DWORD;Attribute:NativeUInt;Value:Pointer;Size:NativeUInt;Previous,ReturnSize:Pointer):BOOL;stdcall;external kernel32 name 'UpdateProcThreadAttribute';
procedure HostFreeAttributes(List:Pointer);stdcall;external kernel32 name 'DeleteProcThreadAttributeList';
function HostSetLimits(Job:THandle;InfoClass:Integer;Info:Pointer;Size:DWORD):BOOL;stdcall;external kernel32 name 'SetInformationJobObject';

constructor TDecoderHost.Create(const Runtime:string;Window:HWND);
begin
  inherited Create;FGuard:=TObject.Create;FStop:=TEvent.Create(nil,True,False,'');FQueue:=TQueue<TBytes>.Create;
  FRuntime:=Runtime;FWindow:=Window;FValue.Rate:=1;FValue.Volume:=-1;FValue.AudioTrack:=-1;FValue.SubtitleTrack:=-1;
end;
destructor TDecoderHost.Destroy;
begin FQueue.Free;FStop.Free;FGuard.Free;inherited;end;
procedure TDecoderHost.Start;
var Keep:IDecoderHost;
begin Keep:=Self;StartOwnedWorker(procedure begin Execute;end,procedure begin Keep.Cancel;end);end;
procedure TDecoderHost.Cancel;
begin FStop.SetEvent;end;
procedure TDecoderHost.Fail(const Code:string);
begin TMonitor.Enter(FGuard);try FValue.ErrorCode:=Code;finally TMonitor.Exit(FGuard);end;end;
function TDecoderHost.Snapshot:TDecoderHostSnapshot;
begin TMonitor.Enter(FGuard);try Result:=FValue;Result.Tracks:=Copy(FValue.Tracks);finally TMonitor.Exit(FGuard);end;end;
function TDecoderHost.Enqueue(Operation:Word;const Payload:TBytes):Boolean;
var Data:TBytes;Header:THostHeader;
begin
  Result:=False;if Length(Payload)>MaximumHostPayload then begin Fail('decoder_command_limit');Exit;end;
  TMonitor.Enter(FGuard);
  try
    if FValue.Exited or (FStop.WaitFor(0)=wrSignaled) or (FQueue.Count>=64) then
    begin FValue.ErrorCode:='decoder_queue_unavailable';Exit;end;
    Inc(FSequence);Header.Magic:=HostMagic;Header.Version:=1;Header.Operation:=Operation;Header.Bytes:=Length(Payload);Header.Sequence:=FSequence;
    SetLength(Data,SizeOf(Header)+Length(Payload));Move(Header,Data[0],SizeOf(Header));
    if Length(Payload)>0 then Move(Payload[0],Data[SizeOf(Header)],Length(Payload));FQueue.Enqueue(Data);Result:=True;
  finally TMonitor.Exit(FGuard);end;
end;
procedure TDecoderHost.SendInteger(Operation:Word;Value:Integer);
var Payload:TBytes;
begin SetLength(Payload,4);Move(Value,Payload[0],4);Enqueue(Operation,Payload);end;
procedure TDecoderHost.Pause(Value:Boolean);begin SendInteger(2,Ord(Value));end;
procedure TDecoderHost.SetMute(Value:Boolean);begin SendInteger(5,Ord(Value));end;
procedure TDecoderHost.SetVolume(Value:Integer);begin SendInteger(4,EnsureRange(Value,0,125));end;
procedure TDecoderHost.SelectAudioTrack(ID:Integer);begin SendInteger(8,ID);end;
procedure TDecoderHost.SelectSubtitleTrack(ID:Integer);begin SendInteger(9,ID);end;
procedure TDecoderHost.Stop;begin Enqueue(7,nil);end;
procedure TDecoderHost.Seek(TimeMS:Int64);
var Payload:TBytes;
begin if (TimeMS<0) or (TimeMS>Int64(365)*86400000) then Exit;SetLength(Payload,8);Move(TimeMS,Payload[0],8);Enqueue(3,Payload);end;
procedure TDecoderHost.SetRate(Value:Single);
var Payload:TBytes;
begin
  if IsNan(Value) or IsInfinite(Value) or (Value<0.25) or (Value>4) then begin Fail('decoder_rate_range');Exit;end;
  SetLength(Payload,4);Move(Value,Payload[0],4);Enqueue(6,Payload);
end;
function SafeHostText(const Value:string;Maximum:Integer):Boolean;
begin Result:=(Length(Value)<=Maximum) and not Value.Contains(#0) and not Value.Contains(#13) and not Value.Contains(#10);end;
function HostString(const Value:string):TBytes;
var Text:TBytes;Count:Cardinal;
begin Text:=TEncoding.UTF8.GetBytes(Value);Count:=Length(Text);SetLength(Result,4+Count);Move(Count,Result[0],4);if Count>0 then Move(Text[0],Result[4],Count);end;
function TDecoderHost.Open(const Value:TDecoderHostOpen):Boolean;
var Payload:TBytes;
begin
  Result:=False;
  if Value.Passthrough or (Value.AudioSlave<>'') then begin Fail('decoder_isolated_profile_pcm_single_source_only');Exit;end;
  if not SafeHostText(Value.Source,32767) or not SafeHostText(Value.UserAgent,2048) or
    not SafeHostText(Value.Referrer,4096) or not SafeHostText(Value.OutputDevice,4096) or
    (Value.StartMS<0) or (Value.StartMS>Int64(365)*86400000) then begin Fail('decoder_open_invalid');Exit;end;
  if not ((Length(Value.Source)>2) and (Value.Source[2]=':')) and not Value.Source.StartsWith('\\') and
    not Value.Source.StartsWith('http://',True) and not Value.Source.StartsWith('https://',True) and
    not Value.Source.StartsWith('rtsp://',True) and not Value.Source.StartsWith('udp://',True) and not Value.Source.StartsWith('rtp://',True) then
  begin Fail('decoder_source_scheme');Exit;end;
  SetLength(Payload,8);Move(Value.StartMS,Payload[0],8);
  Payload:=Payload+HostString(Value.Source)+HostString(Value.UserAgent)+HostString(Value.Referrer)+HostString('')+HostString(Value.OutputDevice);
  Result:=Enqueue(1,Payload);
end;
function TDecoderHost.AddSubtitle(const Filename:string):Boolean;
var URI,Normalized:string;
begin
  Result:=False;if not SafeHostText(Filename,32767) or (Length(Filename)<3) or (Filename[2]<>':') then
  begin Fail('decoder_subtitle_local_path');Exit;end;
  Normalized:=ExpandFileName(Filename).Replace('\','/');URI:='file:///';
  for var Part in Normalized.Split(['/']) do
  begin if Length(URI)>8 then URI:=URI+'/';URI:=URI+TNetEncoding.URL.Encode(Part).Replace('+','%20');end;
  // Preserve drive colon; URL encoding is otherwise per path component.
  URI:=URI.Replace('%3A',':').Replace('%3a',':');Result:=Enqueue(10,HostString(URI));
end;

procedure TDecoderHost.Receive(const Header:THostHeader;const Data:TBytes);
var State:THostState;Version,PointerBytes,Caps:Cardinal;Error:Integer;
  Offset:Integer;Count,Kind,Bytes:Cardinal;ID:Integer;Tracks:TArray<TDecoderHostTrack>;
  function UInt32:Cardinal;
  begin if Offset>Length(Data)-4 then raise Exception.Create('decoder_protocol');Move(Data[Offset],Result,4);Inc(Offset,4);end;
begin
  case Header.Operation of
    100:begin
      if Length(Data)<>12 then raise Exception.Create('decoder_protocol');Move(Data[0],Version,4);Move(Data[4],PointerBytes,4);Move(Data[8],Caps,4);
      if (Version<>1) or (PointerBytes<>SizeOf(Pointer)) then raise Exception.Create('decoder_protocol_abi');
      TMonitor.Enter(FGuard);try FValue.Ready:=True;FValue.Capabilities:=Caps;finally TMonitor.Exit(FGuard);end;
    end;
    101:begin
      if Length(Data)<>SizeOf(State) then raise Exception.Create('decoder_protocol');Move(Data[0],State,SizeOf(State));
      if (State.State<0) or (State.State>7) or IsNan(State.Rate) or IsInfinite(State.Rate) then raise Exception.Create('decoder_protocol_state');
      TMonitor.Enter(FGuard);
      try
        FValue.State:=State.State;FValue.TimeMS:=State.TimeMS;FValue.LengthMS:=State.LengthMS;FValue.Rate:=State.Rate;FValue.Volume:=State.Volume;
        FValue.Muted:=State.Muted<>0;FValue.Seekable:=State.Seekable<>0;FValue.AudioTrack:=State.AudioTrack;FValue.SubtitleTrack:=State.SubtitleTrack;
        if State.LastError<>0 then FValue.ErrorCode:='decoder_operation_'+IntToStr(State.LastError) else FValue.ErrorCode:='';
      finally TMonitor.Exit(FGuard);end;
    end;
    102:begin if Length(Data)<>4 then raise Exception.Create('decoder_protocol');Move(Data[0],Error,4);Fail('decoder_operation_'+IntToStr(Error));end;
    103:begin
      Offset:=0;Count:=UInt32;if Count>128 then raise Exception.Create('decoder_track_limit');SetLength(Tracks,Count);
      for var I:=0 to Integer(Count)-1 do
      begin
        Kind:=UInt32;ID:=Integer(UInt32);Bytes:=UInt32;
        if (Kind>1) or (Bytes>1024) or (Int64(Offset)+Bytes>Length(Data)) then raise Exception.Create('decoder_track_limit');
        Tracks[I].Kind:=Kind;Tracks[I].ID:=ID;Tracks[I].Name:=TEncoding.UTF8.GetString(Data,Offset,Bytes);Inc(Offset,Bytes);
      end;
      if Offset<>Length(Data) then raise Exception.Create('decoder_protocol');
      TMonitor.Enter(FGuard);try FValue.Tracks:=Tracks;finally TMonitor.Exit(FGuard);end;
    end;
  else raise Exception.Create('decoder_protocol');end;
end;

procedure TDecoderHost.Execute;
var InputWrite,InputRead,OutputRead,OutputWrite,NullError,Job:THandle;SI:THostStartup;PI:TProcessInformation;
  SA:TSecurityAttributes;Limits:THostJobLimits;Handles:array[0..2] of THandle;AttributeBytes:NativeUInt;
  AttributesReady,Started,ExpectedExit:Boolean;Executable,ErrorText,Command,PipeName:string;
  Header:THostHeader;Data,CommandBytes:TBytes;Available,Count,ExitCode:Cardinal;LastMessage,StartedAt:UInt64;
  procedure Close(var Handle:THandle);
  begin if (Handle<>0) and (Handle<>INVALID_HANDLE_VALUE) then CloseHandle(Handle);Handle:=0;end;
  procedure Require(Condition:Boolean;const Code:string);
  begin if not Condition then raise Exception.Create(Code);end;
  procedure WriteCommand(const Bytes:TBytes);
  var Overlap:TOverlapped;Waits:array[0..2] of THandle;Written,Status:Cardinal;
  begin
    ZeroMemory(@Overlap,SizeOf(Overlap));Overlap.hEvent:=CreateEvent(nil,True,False,nil);Require(Overlap.hEvent<>0,'decoder_write_event');
    try
      if not WriteFile(InputWrite,Bytes[0],Length(Bytes),Written,@Overlap) then
      begin
        Require(GetLastError=ERROR_IO_PENDING,'decoder_write');
        Waits[0]:=FStop.Handle;Waits[1]:=PI.hProcess;Waits[2]:=Overlap.hEvent;
        Status:=WaitForMultipleObjects(3,@Waits[0],False,10000);
        if Status<>WAIT_OBJECT_0+2 then
        begin
          // Cancel pending I/O and terminate the job before joining the I/O.
          // No uninterruptible anonymous-pipe WriteFile on the controller.
          CancelIoEx(InputWrite,@Overlap);TerminateJobObject(Job,70);
          GetOverlappedResult(InputWrite,Overlap,Written,True);
          raise Exception.Create('decoder_write_timeout_or_cancel');
        end;
        Require(GetOverlappedResult(InputWrite,Overlap,Written,False),'decoder_write');
      end;
      Require(Written=Cardinal(Length(Bytes)),'decoder_short_write');
    finally CloseHandle(Overlap.hEvent);end;
  end;
begin
  InputWrite:=0;InputRead:=0;OutputRead:=0;OutputWrite:=0;NullError:=0;Job:=0;Started:=False;ExpectedExit:=False;AttributesReady:=False;
  ZeroMemory(@SI,SizeOf(SI));ZeroMemory(@PI,SizeOf(PI));
  try
    try
      Require(SizeOf(Header)=16,'decoder_header_abi');Require(SizeOf(THostState)=56,'decoder_state_abi');
      Require(((SizeOf(Pointer)=4) and (SizeOf(Limits)=112)) or ((SizeOf(Pointer)=8) and (SizeOf(Limits)=144)),'decoder_job_abi');
      Executable:=BundledPath('runtime\native\DecoderHost.exe');
      Require(VerifyNativeComponent(Executable,DecoderHostExpectedSHA256,ErrorText),ErrorText);
      Require(FileExists(IncludeTrailingPathDelimiter(FRuntime)+'libvlc.dll') and FileExists(IncludeTrailingPathDelimiter(FRuntime)+'libvlccore.dll'),'decoder_runtime_missing');
      SA.nLength:=SizeOf(SA);SA.bInheritHandle:=True;SA.lpSecurityDescriptor:=nil;
      PipeName:='\\.\pipe\VLCModern.Decoder.'+IntToStr(GetCurrentProcessId)+'.'+TGUID.NewGuid.ToString;
      InputWrite:=CreateNamedPipe(PChar(PipeName),PIPE_ACCESS_OUTBOUND or FILE_FLAG_OVERLAPPED,
        PIPE_TYPE_BYTE or PIPE_READMODE_BYTE or PIPE_WAIT or $8,1,65536,65536,0,nil);
      Require(InputWrite<>INVALID_HANDLE_VALUE,'decoder_input_pipe');
      InputRead:=CreateFile(PChar(PipeName),GENERIC_READ,0,@SA,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
      Require(InputRead<>INVALID_HANDLE_VALUE,'decoder_input_client');
      // CreateFile has connected the local instance. No blocking Connect call.
      Require(CreatePipe(OutputRead,OutputWrite,@SA,65536),'decoder_output_pipe');
      Require(SetHandleInformation(OutputRead,HANDLE_FLAG_INHERIT,0),'decoder_pipe_flags');
      NullError:=CreateFile('NUL',GENERIC_WRITE,FILE_SHARE_READ or FILE_SHARE_WRITE,@SA,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
      Require(NullError<>INVALID_HANDLE_VALUE,'decoder_error_sink');
      SI.Info.cb:=SizeOf(SI);SI.Info.dwFlags:=STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;SI.Info.wShowWindow:=SW_HIDE;
      SI.Info.hStdInput:=InputRead;SI.Info.hStdOutput:=OutputWrite;SI.Info.hStdError:=NullError;
      AttributeBytes:=0;HostInitAttributes(nil,1,0,AttributeBytes);Require((AttributeBytes>0) and (AttributeBytes<=65536),'decoder_attributes');
      GetMem(SI.Attributes,AttributeBytes);Require(HostInitAttributes(SI.Attributes,1,0,AttributeBytes),'decoder_attributes');AttributesReady:=True;
      Handles[0]:=InputRead;Handles[1]:=OutputWrite;Handles[2]:=NullError;
      Require(HostSetAttribute(SI.Attributes,0,$00020002,@Handles[0],SizeOf(Handles),nil,nil),'decoder_handle_list');
      Job:=CreateJobObject(nil,nil);Require(Job<>0,'decoder_job');ZeroMemory(@Limits,SizeOf(Limits));
      Limits.Basic.Flags:=$2000 or $8 or $200;Limits.Basic.Processes:=1;Limits.JobMemory:=NativeUInt(1536)*1024*1024;
      Require(HostSetLimits(Job,9,@Limits,SizeOf(Limits)),'decoder_job_limits');
      Command:=QuotePlatformArgument(Executable)+' '+QuotePlatformArgument(FRuntime)+' '+UIntToStr(NativeUInt(FWindow))+' '+UIntToStr(GetCurrentProcessId);
      UniqueString(Command);
      Require(CreateProcessW(PWideChar(Executable),PWideChar(Command),nil,nil,True,
        CREATE_NO_WINDOW or CREATE_SUSPENDED or $00080000,nil,PWideChar(ExtractFileDir(Executable)),SI.Info,PI),'decoder_start');
      Started:=True;Require(AssignProcessToJobObject(Job,PI.hProcess),'decoder_job_assign');
      Close(InputRead);Close(OutputWrite);Close(NullError);Require(ResumeThread(PI.hThread)<>Cardinal(-1),'decoder_resume');
      TMonitor.Enter(FGuard);try FValue.ProcessID:=PI.dwProcessId;finally TMonitor.Exit(FGuard);end;
      StartedAt:=GetTickCount64;LastMessage:=StartedAt;
      repeat
        if FStop.WaitFor(0)=wrSignaled then begin ExpectedExit:=True;Break;end;
        CommandBytes:=nil;TMonitor.Enter(FGuard);
        try if FValue.Ready and (FQueue.Count>0) then CommandBytes:=FQueue.Dequeue;finally TMonitor.Exit(FGuard);end;
        if Length(CommandBytes)>0 then WriteCommand(CommandBytes);
        Require(PeekNamedPipe(OutputRead,nil,0,nil,@Available,nil),'decoder_pipe_closed');
        if Available>=SizeOf(Header) then
        begin
          Require(PeekNamedPipe(OutputRead,@Header,SizeOf(Header),nil,nil,nil),'decoder_header_read');
          Require((Header.Magic=HostMagic) and (Header.Version=1) and (Header.Bytes<=MaximumHostPayload),'decoder_protocol');
          if Available>=SizeOf(Header)+Header.Bytes then
          begin
            Require(ReadFile(OutputRead,Header,SizeOf(Header),Count,nil) and (Count=SizeOf(Header)),'decoder_header_read');
            SetLength(Data,Header.Bytes);
            if Header.Bytes>0 then Require(ReadFile(OutputRead,Data[0],Header.Bytes,Count,nil) and (Count=Header.Bytes),'decoder_payload_read');
            Receive(Header,Data);LastMessage:=GetTickCount64;
          end;
        end;
        if WaitForSingleObject(PI.hProcess,0)=WAIT_OBJECT_0 then
        begin GetExitCodeProcess(PI.hProcess,ExitCode);raise Exception.Create('decoder_process_exit_'+IntToStr(ExitCode));end;
        Require(GetTickCount64-LastMessage<30000,'decoder_heartbeat_timeout');
        FStop.WaitFor(5);
      until False;
    except on E:Exception do if FStop.WaitFor(0)<>wrSignaled then Fail(Copy(E.Message,1,128)) else ExpectedExit:=True;end;
  finally
    if Started then
    begin
      // Killing this Job terminates the decoder, including a hung codec. Wait
      // on the real process handle before closing pipes or reporting Exited.
      if WaitForSingleObject(PI.hProcess,0)<>WAIT_OBJECT_0 then
      begin if (Job=0) or not TerminateJobObject(Job,71) then TerminateProcess(PI.hProcess,71);end;
      WaitForSingleObject(PI.hProcess,INFINITE);
    end;
    Close(InputWrite);Close(InputRead);Close(OutputRead);Close(OutputWrite);Close(NullError);
    Close(PI.hThread);Close(PI.hProcess);Close(Job);
    if AttributesReady then HostFreeAttributes(SI.Attributes);if SI.Attributes<>nil then FreeMem(SI.Attributes);
    TMonitor.Enter(FGuard);try FValue.Ready:=False;FValue.Exited:=True;FValue.Crashed:=not ExpectedExit;finally TMonitor.Exit(FGuard);end;
  end;
end;

function StartDecoderHost(const RuntimeDirectory:string;Window:HWND;out Host:IDecoderHost;out ErrorText:string):Boolean;
var Value:TDecoderHost;Owner:Cardinal;
begin
  Host:=nil;Result:=False;ErrorText:='';Owner:=0;GetWindowThreadProcessId(Window,@Owner);
  if not IsWindow(Window) or (Owner<>GetCurrentProcessId) or not SafeHostText(RuntimeDirectory,30000) or (Length(RuntimeDirectory)<3) then
  begin ErrorText:='decoder_start_options';Exit;end;
  Value:=TDecoderHost.Create(RuntimeDirectory,Window);Host:=Value;
  try Value.Start;Result:=True;except Host:=nil;ErrorText:='decoder_worker_unavailable';end;
end;
end.
