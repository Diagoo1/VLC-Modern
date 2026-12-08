unit PlatformProcess;

{$ALIGN 8} // Win32/Win64 JobObject structures follow the Windows ABI.

interface

uses System.SysUtils;

function QuotePlatformArgument(const Value: string): string;
function RunPlatformProcess(const Executable: string; const Arguments: TArray<string>;
  const WorkingDirectory: string; TimeoutMS: Cardinal; const Cancel: TFunc<Boolean>;
  out Output, ErrorText: string; out ExitCode: Cardinal): Boolean;

implementation

uses Winapi.Windows, System.Classes, System.Math;

const
  // Core metadata remains capped at 1 MiB by its parser. The separate optional
  // storyboard row is capped by yt-dlp's JSON precision and parsed independently.
  MaximumOutputBytes = 2 * 1024 * 1024;
  AttributeHandleList = $00020002;
  ExtendedStartupInfo = $00080000;
  JobKillOnClose = $00002000;
  JobActiveProcess = $00000008;
  JobMemory = $00000200;

type
  TPlatformStartupInfoEx = record
    StartupInfo: TStartupInfoW;
    AttributeList: Pointer;
  end;
  TPlatformBasicJobLimits = record
    ProcessTime, JobTime: Int64;
    LimitFlags: Cardinal;
    MinWorkingSet, MaxWorkingSet: NativeUInt;
    ActiveProcesses: Cardinal;
    Affinity: NativeUInt;
    Priority, Scheduling: Cardinal;
  end;
  TPlatformJobIO = record
    ReadOperations, WriteOperations, OtherOperations: UInt64;
    ReadBytes, WriteBytes, OtherBytes: UInt64;
  end;
  TPlatformJobAccounting = record
    UserTime,KernelTime,ThisUserTime,ThisKernelTime:Int64;
    PageFaults,TotalProcesses,ActiveProcesses,TerminatedProcesses:Cardinal;
  end;
  TPlatformExtendedJobLimits = record
    Basic: TPlatformBasicJobLimits;
    IO: TPlatformJobIO;
    ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory: NativeUInt;
  end;

function InitAttributes(List: Pointer; Count, Flags: DWORD; var Bytes: NativeUInt): BOOL; stdcall;
  external kernel32 name 'InitializeProcThreadAttributeList';
function UpdateAttributes(List: Pointer; Flags: DWORD; Attribute: NativeUInt;
  Value: Pointer; Size: NativeUInt; Previous, ReturnSize: Pointer): BOOL; stdcall;
  external kernel32 name 'UpdateProcThreadAttribute';
procedure DeleteAttributes(List: Pointer); stdcall;
  external kernel32 name 'DeleteProcThreadAttributeList';
function SetJobLimits(Job: THandle; InfoClass: Integer; Info: Pointer; Size: DWORD): BOOL; stdcall;
  external kernel32 name 'SetInformationJobObject';
function QueryPlatformJob(Job:THandle;InfoClass:Integer;Info:Pointer;Size:DWORD;Returned:Pointer):BOOL;stdcall;
  external kernel32 name 'QueryInformationJobObject';

function QuotePlatformArgument(const Value: string): string;
var SlashCount: Integer;
begin
  Result := '"'; SlashCount := 0;
  for var C in Value do
  begin
    if C = '\' then begin Inc(SlashCount); Continue; end;
    if C = '"' then
      Result := Result + StringOfChar('\', SlashCount * 2 + 1) + C
    else
      Result := Result + StringOfChar('\', SlashCount) + C;
    SlashCount := 0;
  end;
  Result := Result + StringOfChar('\', SlashCount * 2) + '"';
end;

function RunPlatformProcess(const Executable: string; const Arguments: TArray<string>;
  const WorkingDirectory: string; TimeoutMS: Cardinal; const Cancel: TFunc<Boolean>;
  out Output, ErrorText: string; out ExitCode: Cardinal): Boolean;
var SA: TSecurityAttributes; ReadPipe, WritePipe, NulInput, Job: THandle;
  SI: TPlatformStartupInfoEx; PI: TProcessInformation; Limits: TPlatformExtendedJobLimits;
  Handles: array[0..1] of THandle; AttributeBytes: NativeUInt;
  AttributesReady, ProcessStarted, ProcessEnded, JobAssigned: Boolean;
  Accounting:TPlatformJobAccounting;
  Command: string; Buffer: array[0..16383] of Byte;
  Pending, ReadCount, WaitResult: Cardinal; Bytes: TBytesStream;
  Deadline: UInt64; Directory: PWideChar;
begin
  Result := False; Output := ''; ErrorText := ''; ExitCode := Cardinal(-1);
  ReadPipe := 0; WritePipe := 0; NulInput := INVALID_HANDLE_VALUE; Job := 0;
  AttributesReady := False; ProcessStarted := False; ProcessEnded := False; JobAssigned:=False;
  ZeroMemory(@SI, SizeOf(SI)); ZeroMemory(@PI, SizeOf(PI));
  Bytes := TBytesStream.Create;
  try
    try
      if ((SizeOf(Pointer) = 4) and (SizeOf(Limits) <> 112)) or
         ((SizeOf(Pointer) = 8) and (SizeOf(Limits) <> 144)) then
        raise Exception.Create('Unsupported Windows job information ABI.');
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('Video preparation cancelled.');
      if (TimeoutMS = 0) or (TimeoutMS > 120000) then
        raise Exception.Create('Invalid video resolver deadline.');
      if (Executable='') or Executable.Contains(#0) then raise Exception.Create('Invalid video resolver path.');
      Command := QuotePlatformArgument(Executable);
      for var Arg in Arguments do
      begin
        if Arg.Contains(#0) then raise Exception.Create('Invalid video resolver argument.');
        Command := Command + ' ' + QuotePlatformArgument(Arg);
      end;
      if Length(Command) > 30000 then raise Exception.Create('Video resolver command is too long.');
      SA.nLength := SizeOf(SA); SA.bInheritHandle := True; SA.lpSecurityDescriptor := nil;
      if not CreatePipe(ReadPipe, WritePipe, @SA, 0) then RaiseLastOSError;
      if not SetHandleInformation(ReadPipe, HANDLE_FLAG_INHERIT, 0) then RaiseLastOSError;
      NulInput := CreateFile('NUL', GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE,
        @SA, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
      if NulInput = INVALID_HANDLE_VALUE then RaiseLastOSError;
      SI.StartupInfo.cb := SizeOf(SI);
      SI.StartupInfo.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
      SI.StartupInfo.wShowWindow := SW_HIDE;
      SI.StartupInfo.hStdInput := NulInput;
      SI.StartupInfo.hStdOutput := WritePipe; SI.StartupInfo.hStdError := WritePipe;
      AttributeBytes := 0;
      InitAttributes(nil, 1, 0, AttributeBytes);
      if (AttributeBytes = 0) or (AttributeBytes > 65536) then RaiseLastOSError;
      GetMem(SI.AttributeList, AttributeBytes);
      if not InitAttributes(SI.AttributeList, 1, 0, AttributeBytes) then RaiseLastOSError;
      AttributesReady := True;
      Handles[0] := WritePipe; Handles[1] := NulInput;
      if not UpdateAttributes(SI.AttributeList, 0, AttributeHandleList,
        @Handles[0], SizeOf(Handles), nil, nil) then RaiseLastOSError;
      Job := CreateJobObject(nil, nil);
      if Job = 0 then RaiseLastOSError;
      ZeroMemory(@Limits, SizeOf(Limits));
      Limits.Basic.LimitFlags := JobKillOnClose or JobActiveProcess or JobMemory;
      Limits.Basic.ActiveProcesses := 6;
      Limits.JobMemory := 384 * 1024 * 1024;
      if not SetJobLimits(Job, 9, @Limits, SizeOf(Limits)) then RaiseLastOSError;
      Directory := nil;
      if WorkingDirectory <> '' then Directory := PWideChar(WorkingDirectory);
      UniqueString(Command);
      if not CreateProcessW(PWideChar(Executable), PWideChar(Command), nil, nil, True,
        CREATE_NO_WINDOW or CREATE_SUSPENDED or BELOW_NORMAL_PRIORITY_CLASS or ExtendedStartupInfo,
        nil, Directory, SI.StartupInfo, PI) then RaiseLastOSError;
      ProcessStarted := True;
      // Assign before ResumeThread, so every Python/JavaScript child belongs to
      // the same kill-on-close job. Never launch an uncontained fallback process.
      if not AssignProcessToJobObject(Job, PI.hProcess) then
        raise Exception.Create('Windows could not isolate the video resolver process.');
      JobAssigned:=True;
      CloseHandle(WritePipe); WritePipe := 0;
      CloseHandle(NulInput); NulInput := INVALID_HANDLE_VALUE;
      if ResumeThread(PI.hThread) = Cardinal(-1) then RaiseLastOSError;
      Deadline := GetTickCount64 + TimeoutMS;
      repeat
        if Assigned(Cancel) and Cancel() then raise EAbort.Create('Video preparation cancelled.');
        if GetTickCount64 >= Deadline then raise Exception.Create('Video preparation timed out.');
        Pending := 0;
        if PeekNamedPipe(ReadPipe, nil, 0, nil, @Pending, nil) then
        begin
          if Pending > 0 then
          begin
            if not ReadFile(ReadPipe, Buffer, Min(Pending, Cardinal(SizeOf(Buffer))), ReadCount, nil) then
              RaiseLastOSError;
            if Bytes.Size > MaximumOutputBytes - ReadCount then
              raise Exception.Create('Video resolver returned too much data.');
            if ReadCount > 0 then Bytes.WriteBuffer(Buffer, ReadCount);
            Continue;
          end;
        end
        else if GetLastError <> ERROR_BROKEN_PIPE then RaiseLastOSError;
        WaitResult := WaitForSingleObject(PI.hProcess, 25);
        if WaitResult = WAIT_FAILED then RaiseLastOSError;
        if WaitResult = WAIT_OBJECT_0 then
        begin
          ProcessEnded := True;
          // Drain once more after exit; a final write may race the prior peek.
          Pending := 0;
          if PeekNamedPipe(ReadPipe, nil, 0, nil, @Pending, nil) and (Pending > 0) then Continue;
          Break;
        end;
      until False;
      if not GetExitCodeProcess(PI.hProcess, ExitCode) then RaiseLastOSError;
      Output := TEncoding.UTF8.GetString(Bytes.Bytes, 0, Integer(Bytes.Size));
      Result := ExitCode = 0;
      if not Result then ErrorText := 'Video resolver could not prepare this stream.';
    except
      on E: Exception do ErrorText := E.Message;
    end;
  finally
    // Keep ownership of the immutable runtime/staged files until every child
    // has actually exited. This function runs on an owning worker only.
    if JobAssigned then TerminateJobObject(Job,ERROR_CANCELLED);
    if ProcessStarted then
    begin
      if not ProcessEnded and (WaitForSingleObject(PI.hProcess, 0) <> WAIT_OBJECT_0) then
        TerminateProcess(PI.hProcess, ERROR_CANCELLED); // also covers assignment failure
      WaitForSingleObject(PI.hProcess, INFINITE);
      CloseHandle(PI.hThread); CloseHandle(PI.hProcess);
    end;
    if JobAssigned then
      repeat
        ZeroMemory(@Accounting,SizeOf(Accounting));
        if QueryPlatformJob(Job,1,@Accounting,SizeOf(Accounting),nil) and
          (Accounting.ActiveProcesses=0) then Break;
        Sleep(10);
      until False;
    if Job<>0 then CloseHandle(Job);
    if AttributesReady then DeleteAttributes(SI.AttributeList);
    if SI.AttributeList <> nil then FreeMem(SI.AttributeList);
    if ReadPipe <> 0 then CloseHandle(ReadPipe);
    if WritePipe <> 0 then CloseHandle(WritePipe);
    if NulInput <> INVALID_HANDLE_VALUE then CloseHandle(NulInput);
    Bytes.Free;
  end;
end;

end.
