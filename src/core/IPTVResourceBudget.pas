unit IPTVResourceBudget;

interface

// Cache budgets are additive: 24 MiB on small machines, 48 MiB otherwise.
// Native decoder working buffers, window surfaces and LibVLC are separate.
function IPTVDecodedArtworkBudget:Int64;
function IPTVDecodedEntryLimit:Integer;
function IPTVPosterEntryLimit:Integer;
function IPTVCardRasterBudget:Int64;
function IPTVArtworkWorkerLimit:Integer;

implementation

uses Winapi.Windows;

var SmallMachine:Boolean=True;
    WorkerLimit:Integer=1;

function IPTVDecodedArtworkBudget:Int64;
// Room for several full screens of posters (about 1.3 MB each), so going back
// to a section shows its pictures at once instead of reading them again.
begin if SmallMachine then Result:=24*1024*1024 else Result:=112*1024*1024; end;
function IPTVDecodedEntryLimit:Integer;
begin if SmallMachine then Result:=96 else Result:=400; end;
function IPTVPosterEntryLimit:Integer;
begin
  // Every composed poster is at most 320*480*4 bytes; tiny backdrops share
  // this conservative count budget so there can be no unaccounted cache.
  if SmallMachine then Result:=(8*1024*1024) div (320*480*4)
  else Result:=(48*1024*1024) div (320*480*4);
end;
function IPTVCardRasterBudget:Int64;
begin if SmallMachine then Result:=4*1024*1024 else Result:=8*1024*1024; end;
function IPTVArtworkWorkerLimit:Integer;
begin Result:=WorkerLimit; end;

procedure DetectBudget;
var Memory:TMemoryStatusEx; CPU:TSystemInfo;
begin
  ZeroMemory(@Memory,SizeOf(Memory)); Memory.dwLength:=SizeOf(Memory);
  if GlobalMemoryStatusEx(Memory) then SmallMachine:=Memory.ullTotalPhys<UInt64(4)*1024*1024*1024;
  GetNativeSystemInfo(CPU);
  if CPU.dwNumberOfProcessors>=2 then WorkerLimit:=2;
  // Four on a larger machine, but never more than two of them on the network
  // (TakeDownload): the others only read pictures already on this computer.
  if not SmallMachine and (CPU.dwNumberOfProcessors>=4) then WorkerLimit:=4;
end;

initialization
  DetectBudget;
end.
