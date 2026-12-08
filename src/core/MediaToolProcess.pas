unit MediaToolProcess;

{$ALIGN 8}

interface

uses System.SysUtils;

type
  TMediaToolProgress = record
    OutTimeMS, TotalBytes, Frame: Int64;
    Speed: Double;
    Finished: Boolean;
  end;
  TMediaToolProgressProc = reference to procedure(const Value: TMediaToolProgress);
  // Synchronous, bounded chunks. The caller owns backpressure and must not
  // retain an unbounded queue. Raising stops/joins the contained process tree.
  TMediaToolOutputProc = reference to procedure(const Data: TBytes; Count: Integer);
  TMediaToolRunOptions = record
    TimeoutMS, MemoryLimitMB, ProcessLimit, MaximumOutputBytes: Cardinal;
    ParseProgress, CaptureOutput: Boolean;
    RestrictCurrentUser:Boolean; // optional service planner only; defaults False
    StreamLimitBytes: Int64; // 0: caller ring/output quota + wall deadline
    StdoutSink: TMediaToolOutputProc;
  end;
  TMediaToolRunResult = record
    ExitCode: Cardinal;
    Output, ErrorCode: string;
    Cancelled, TimedOut: Boolean;
    StreamBytes: Int64;
  end;

function DefaultMediaToolRunOptions(TimeoutMS: Cardinal = 120000): TMediaToolRunOptions;
function ParseMediaToolProgressLine(const Line: string; var Value: TMediaToolProgress): Boolean;
// Worker-only. Does not return until the started process is actually joined.
// Arguments/error text are never written to a log; raw stderr is not returned.
function RunMediaToolProcess(const Executable: string; const Arguments: TArray<string>;
  const WorkingDirectory: string; const Options: TMediaToolRunOptions;
  const Cancel: TFunc<Boolean>; const Progress: TMediaToolProgressProc;
  out Run: TMediaToolRunResult): Boolean;

implementation

uses Winapi.Windows, System.Classes, System.Math, PlatformProcess, MediaToolToken;

const AttributeHandleList=$00020002; ExtendedStartupInfo=$00080000;
  JobKillOnClose=$00002000; JobActiveProcess=$00000008; JobMemory=$00000200;

type
  TMediaStartupInfoEx=record Info:TStartupInfoW; Attributes:Pointer; end;
  TMediaBasicLimits=record
    ProcessTime,JobTime:Int64; Flags:Cardinal; MinimumWorkingSet,MaximumWorkingSet:NativeUInt;
    Processes:Cardinal; Affinity:NativeUInt; Priority,Scheduling:Cardinal;
  end;
  TMediaJobIO=record ReadOps,WriteOps,OtherOps,ReadBytes,WriteBytes,OtherBytes:UInt64; end;
  TMediaJobLimits=record Basic:TMediaBasicLimits; IO:TMediaJobIO;
    ProcessMemory,JobMemory,PeakProcessMemory,PeakJobMemory:NativeUInt; end;
  TMediaJobAccounting=record
    UserTime,KernelTime,ThisUserTime,ThisKernelTime:Int64;
    PageFaults,TotalProcesses,ActiveProcesses,TerminatedProcesses:Cardinal;
  end;
  EMediaToolFailure=class(Exception);

function InitMediaAttributes(List:Pointer; Count,Flags:DWORD;var Bytes:NativeUInt):BOOL;stdcall;
  external kernel32 name 'InitializeProcThreadAttributeList';
function SetMediaAttribute(List:Pointer;Flags:DWORD;Attribute:NativeUInt;Value:Pointer;
  Size:NativeUInt;Previous,ReturnSize:Pointer):BOOL;stdcall;
  external kernel32 name 'UpdateProcThreadAttribute';
procedure FreeMediaAttributes(List:Pointer);stdcall;
  external kernel32 name 'DeleteProcThreadAttributeList';
function SetMediaJobLimits(Job:THandle;InfoClass:Integer;Info:Pointer;Size:DWORD):BOOL;stdcall;
  external kernel32 name 'SetInformationJobObject';
function QueryMediaJob(Job:THandle;InfoClass:Integer;Info:Pointer;Size:DWORD;Returned:Pointer):BOOL;stdcall;
  external kernel32 name 'QueryInformationJobObject';

function DefaultMediaToolRunOptions(TimeoutMS:Cardinal):TMediaToolRunOptions;
begin
  Result:=Default(TMediaToolRunOptions); Result.TimeoutMS:=TimeoutMS;
  Result.MemoryLimitMB:=768; Result.ProcessLimit:=2;
  Result.MaximumOutputBytes:=4*1024*1024;
end;

function ParseMediaToolProgressLine(const Line:string;var Value:TMediaToolProgress):Boolean;
var Key,Data:string; At:Integer; Number:Int64; Rate:Double; Format:TFormatSettings;
begin
  Result:=False;
  if (Length(Line)=0) or (Length(Line)>256) then Exit;
  At:=Pos('=',Line); if At<2 then Exit;
  Key:=Copy(Line,1,At-1); Data:=Trim(Copy(Line,At+1,MaxInt));
  if (Key='out_time_us') or (Key='out_time_ms') then
  begin
    // FFmpeg's historical out_time_ms key is microseconds too.
    if TryStrToInt64(Data,Number) and (Number>=0) then Value.OutTimeMS:=Number div 1000;
  end
  else if (Key='total_size') or (Key='frame') then
  begin
    if TryStrToInt64(Data,Number) and (Number>=0) then
      if Key='frame' then Value.Frame:=Number else Value.TotalBytes:=Number;
  end
  else if Key='speed' then
  begin
    if Data.EndsWith('x') then Delete(Data,Length(Data),1);
    Format:=TFormatSettings.Invariant;
    if TryStrToFloat(Data,Rate,Format) and not IsNan(Rate) and not IsInfinite(Rate) and
      (Rate>=0) and (Rate<=100000) then Value.Speed:=Rate;
  end
  else if Key='progress' then
  begin
    if (Data<>'continue') and (Data<>'end') then Exit;
    Value.Finished:=Data='end'; Result:=True;
  end;
end;

function RunMediaToolProcess(const Executable:string;const Arguments:TArray<string>;
  const WorkingDirectory:string;const Options:TMediaToolRunOptions;
  const Cancel:TFunc<Boolean>;const Progress:TMediaToolProgressProc;
  out Run:TMediaToolRunResult):Boolean;
var SA:TSecurityAttributes; OutRead,OutWrite,ErrRead,ErrWrite,NulInput,Job:THandle;
  SI:TMediaStartupInfoEx; PI:TProcessInformation; Limits:TMediaJobLimits;
  Handles:array[0..2] of THandle; AttributeBytes:NativeUInt;
  AttributesReady,Started,Ended,DidRead,JobAssigned:Boolean; Command:string; Directory:PWideChar;
  Accounting:TMediaJobAccounting;RestrictedToken:THandle;TokenEnvironment:Pointer;
  Captured:TBytesStream; Deadline,LastProgress:UInt64; Value:TMediaToolProgress;
  OutLine,ErrLine:AnsiString; DropOutLine,DropErrLine:Boolean;
  procedure Fail(const Code:string);
  begin raise EMediaToolFailure.Create(Code); end;
  procedure Check;
  begin
    if Assigned(Cancel) and Cancel() then
    begin Run.Cancelled:=True; Fail('cancelled'); end;
    if GetTickCount64>=Deadline then
    begin Run.TimedOut:=True; Fail('timeout'); end;
  end;
  procedure FeedProgress(const Data:TBytes;Count:Integer;var Line:AnsiString;var Dropping:Boolean);
  begin
    if not Options.ParseProgress then Exit;
    for var I:=0 to Count-1 do
      if Data[I]=10 then
      begin
        if not Dropping and ParseMediaToolProgressLine(string(Line),Value) and Assigned(Progress) and
          (Value.Finished or (GetTickCount64-LastProgress>=100)) then
        begin LastProgress:=GetTickCount64; Progress(Value); end;
        Line:=''; Dropping:=False;
      end
      else if Data[I]<>13 then
      begin
        if Length(Line)>=4096 then begin Line:=''; Dropping:=True; end;
        if not Dropping then Line:=Line+AnsiChar(Data[I]);
      end;
  end;
  function Drain(Pipe:THandle;IsOutput:Boolean):Boolean;
  var Pending,Count:Cardinal; Data:TBytes;
  begin
    Result:=False; Pending:=0;
    if not PeekNamedPipe(Pipe,nil,0,nil,@Pending,nil) then
    begin if GetLastError<>ERROR_BROKEN_PIPE then Fail('pipe_read_failed'); Exit; end;
    if Pending=0 then Exit;
    SetLength(Data,Min(Pending,Cardinal(65536)));
    if not ReadFile(Pipe,Data[0],Length(Data),Count,nil) then Fail('pipe_read_failed');
    if Count=0 then Exit;
    Result:=True;
    if IsOutput and Assigned(Options.StdoutSink) then
    begin
      if (Run.StreamBytes>High(Int64)-Count) or
        ((Options.StreamLimitBytes>0) and (Run.StreamBytes+Count>Options.StreamLimitBytes)) then Fail('stream_limit');
      Inc(Run.StreamBytes,Count); Options.StdoutSink(Data,Integer(Count));
    end
    else if IsOutput then
    begin
      if Options.CaptureOutput then
      begin
        if Captured.Size>Int64(Options.MaximumOutputBytes)-Count then Fail('output_limit');
        Captured.WriteBuffer(Data[0],Count);
      end;
      FeedProgress(Data,Integer(Count),OutLine,DropOutLine);
    end
    else FeedProgress(Data,Integer(Count),ErrLine,DropErrLine);
  end;
  procedure Close(var Handle:THandle);
  begin if (Handle<>0) and (Handle<>INVALID_HANDLE_VALUE) then CloseHandle(Handle);Handle:=0;end;
begin
  Result:=False; Run:=Default(TMediaToolRunResult); Run.ExitCode:=Cardinal(-1);
  RestrictedToken:=0;TokenEnvironment:=nil;
  OutRead:=0;OutWrite:=0;ErrRead:=0;ErrWrite:=0;NulInput:=0;Job:=0;
  AttributesReady:=False;Started:=False;Ended:=False;JobAssigned:=False;LastProgress:=0;
  OutLine:='';ErrLine:='';DropOutLine:=False;DropErrLine:=False;
  ZeroMemory(@SI,SizeOf(SI));ZeroMemory(@PI,SizeOf(PI));
  Value:=Default(TMediaToolProgress); Captured:=TBytesStream.Create;
  Deadline:=GetTickCount64+Options.TimeoutMS;
  try
    try
      if (Options.TimeoutMS=0) or ((Options.TimeoutMS>24*60*60*1000) and not Options.RestrictCurrentUser) or
        (Options.TimeoutMS>26*60*60*1000) or
        (Options.MemoryLimitMB<64) or (Options.MemoryLimitMB>2048) or
        (Options.ProcessLimit<1) or (Options.ProcessLimit>8) or
        (Options.MaximumOutputBytes>16*1024*1024) or (Options.StreamLimitBytes<0) then Fail('invalid_limits');
      if ((SizeOf(Pointer)=4) and (SizeOf(Limits)<>112)) or
        ((SizeOf(Pointer)=8) and (SizeOf(Limits)<>144)) then Fail('job_abi');
      if (Executable='') or Executable.Contains(#0) or not FileExists(Executable) then Fail('runtime_missing');
      if (Length(Executable)<3) or not ((Executable[2]=':') or Executable.StartsWith('\\')) then Fail('runtime_path');
      Command:=QuotePlatformArgument(Executable);
      for var Argument in Arguments do
      begin if Argument.Contains(#0) then Fail('invalid_argument');Command:=Command+' '+QuotePlatformArgument(Argument);end;
      if Length(Command)>30000 then Fail('command_limit');
      Check;
      SA.nLength:=SizeOf(SA);SA.bInheritHandle:=True;SA.lpSecurityDescriptor:=nil;
      if not CreatePipe(OutRead,OutWrite,@SA,0) or not CreatePipe(ErrRead,ErrWrite,@SA,0) then Fail('pipe_create_failed');
      if not SetHandleInformation(OutRead,HANDLE_FLAG_INHERIT,0) or
        not SetHandleInformation(ErrRead,HANDLE_FLAG_INHERIT,0) then Fail('pipe_setup_failed');
      NulInput:=CreateFile('NUL',GENERIC_READ,FILE_SHARE_READ or FILE_SHARE_WRITE,@SA,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
      if NulInput=INVALID_HANDLE_VALUE then Fail('stdin_failed');
      SI.Info.cb:=SizeOf(SI);SI.Info.dwFlags:=STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
      SI.Info.wShowWindow:=SW_HIDE;SI.Info.hStdInput:=NulInput;SI.Info.hStdOutput:=OutWrite;SI.Info.hStdError:=ErrWrite;
      AttributeBytes:=0;InitMediaAttributes(nil,1,0,AttributeBytes);
      if (AttributeBytes=0) or (AttributeBytes>65536) then Fail('handle_attributes');
      GetMem(SI.Attributes,AttributeBytes);
      if not InitMediaAttributes(SI.Attributes,1,0,AttributeBytes) then Fail('handle_attributes');
      AttributesReady:=True;Handles[0]:=OutWrite;Handles[1]:=ErrWrite;Handles[2]:=NulInput;
      if not SetMediaAttribute(SI.Attributes,0,AttributeHandleList,@Handles[0],SizeOf(Handles),nil,nil) then Fail('handle_attributes');
      Job:=CreateJobObject(nil,nil);if Job=0 then Fail('job_create_failed');
      ZeroMemory(@Limits,SizeOf(Limits));Limits.Basic.Flags:=JobKillOnClose or JobActiveProcess or JobMemory;
      Limits.Basic.Processes:=Options.ProcessLimit;Limits.JobMemory:=NativeUInt(Options.MemoryLimitMB)*1024*1024;
      if not SetMediaJobLimits(Job,9,@Limits,SizeOf(Limits)) then Fail('job_limits');
      Directory:=nil;if WorkingDirectory<>'' then Directory:=PWideChar(WorkingDirectory);
      UniqueString(Command);
      if Options.RestrictCurrentUser then
      begin
        if not CreateRestrictedMediaToken(RestrictedToken) then Fail('restricted_token_failed');
        if not CreateMediaTokenEnvironment(RestrictedToken,TokenEnvironment) then Fail('restricted_environment_failed');
        if not CreateRestrictedMediaProcess(RestrictedToken,PWideChar(Executable),PWideChar(Command),True,
          CREATE_NO_WINDOW or CREATE_SUSPENDED or BELOW_NORMAL_PRIORITY_CLASS or ExtendedStartupInfo,
          TokenEnvironment,Directory,SI.Info,PI) then
        begin
          if GetLastError=ERROR_PRIVILEGE_NOT_HELD then Fail('restricted_quota_privilege_required');
          Fail('restricted_process_start_failed');
        end;
      end
      else if not CreateProcessW(PWideChar(Executable),PWideChar(Command),nil,nil,True,
        CREATE_NO_WINDOW or CREATE_SUSPENDED or BELOW_NORMAL_PRIORITY_CLASS or ExtendedStartupInfo,
        nil,Directory,SI.Info,PI) then Fail('process_start_failed');
      Started:=True;
      if not AssignProcessToJobObject(Job,PI.hProcess) then Fail('process_isolation_failed');
      JobAssigned:=True;
      Close(OutWrite);Close(ErrWrite);Close(NulInput);
      if ResumeThread(PI.hThread)=Cardinal(-1) then Fail('process_resume_failed');
      repeat
        Check;
        DidRead:=Drain(OutRead,True);DidRead:=Drain(ErrRead,False) or DidRead;
        var WaitResult:=WaitForSingleObject(PI.hProcess,0);
        if WaitResult=WAIT_FAILED then Fail('process_wait_failed');
        if WaitResult=WAIT_OBJECT_0 then
        begin
          Ended:=True;
          if not DidRead then Break;
        end
        else if not DidRead then WaitForSingleObject(PI.hProcess,25);
      until False;
      if not GetExitCodeProcess(PI.hProcess,Run.ExitCode) then Fail('exit_code_failed');
      if Options.CaptureOutput and not Assigned(Options.StdoutSink) then
        Run.Output:=TEncoding.UTF8.GetString(Captured.Bytes,0,Integer(Captured.Size));
      Result:=Run.ExitCode=0;
      if not Result then Run.ErrorCode:='tool_failed';
    except
      on E:EMediaToolFailure do Run.ErrorCode:=E.Message;
      on E:Exception do Run.ErrorCode:='tool_operation_failed'; // never expose URL, path, headers or raw stderr
    end;
  finally
    // The owning worker retains all leases/output files until termination has
    // actually completed. No short timed wait followed by native-resource free.
    if JobAssigned then TerminateJobObject(Job,ERROR_CANCELLED);
    if Started then
    begin
      if not Ended and (WaitForSingleObject(PI.hProcess,0)<>WAIT_OBJECT_0) then TerminateProcess(PI.hProcess,ERROR_CANCELLED);
      WaitForSingleObject(PI.hProcess,INFINITE);
      Close(PI.hThread);Close(PI.hProcess);
    end;
    if JobAssigned then
      repeat
        ZeroMemory(@Accounting,SizeOf(Accounting));
        if QueryMediaJob(Job,1,@Accounting,SizeOf(Accounting),nil) and
          (Accounting.ActiveProcesses=0) then Break;
        // Keep ownership if the OS cannot yet confirm child-tree teardown.
        // This wait is on the caller's worker, never a VCL thread.
        Sleep(10);
      until False;
    Close(Job);
    if AttributesReady then FreeMediaAttributes(SI.Attributes);
    if SI.Attributes<>nil then FreeMem(SI.Attributes);
    Close(OutRead);Close(OutWrite);Close(ErrRead);Close(ErrWrite);Close(NulInput);
    DestroyMediaTokenEnvironment(TokenEnvironment);Close(RestrictedToken);
    Captured.Free;
  end;
end;

end.
