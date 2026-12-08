unit CoreAudioWorkerLifetime;

interface

uses Winapi.Windows, System.SysUtils;

// Compatibility API. Audio and other explicitly owned native workers share
// the same bounded registry and actual thread-exit shutdown barrier.
procedure StartCoreAudioWorker(const Work, Cancel: TProc);
function ShutdownCoreAudioWorkers(TimeoutMS: Cardinal): Boolean;

implementation

uses OwnedWorkerLifetime;

procedure StartCoreAudioWorker(const Work, Cancel: TProc);
begin StartOwnedWorker(Work, Cancel); end;

function ShutdownCoreAudioWorkers(TimeoutMS: Cardinal): Boolean;
begin Result := ShutdownOwnedWorkers(TimeoutMS); end;

end.
