unit SystemMediaControls;

interface

uses Winapi.Windows, System.SysUtils;

type
  TSystemMediaUpdate = record
    Title, Artist, Album, ArtworkPath: string;
    PositionMS, DurationMS: Int64;
    State: Cardinal; // 0 stopped, 1 playing, 2 paused, 3 opening/buffering
    CanSeek, CanNext, CanPrevious: Boolean;
  end;
  TSystemMediaCommand = record
    Command: Cardinal; // 1 play, 2 pause, 3 stop, 4 next, 5 previous, 6 absolute seek
    PositionMS: Int64;
  end;
  TSystemMediaStatus = record
    Available, Finished: Boolean;
    ErrorCode: string;
  end;
  ISystemMediaControls = interface
    ['{A9A4C533-AE39-4210-AABF-BBAE99190BEF}']
    procedure Update(const Value: TSystemMediaUpdate);
    function Poll(out Command: TSystemMediaCommand): Boolean;
    function Status: TSystemMediaStatus;
    procedure Cancel;
  end;

// UI creates a worker-backed session and polls commands. The Win10 API is
// optional; unavailable on Win7 leaves the existing WM_APPCOMMAND path intact.
function StartSystemMediaControls(Window: HWND): ISystemMediaControls;

implementation

uses System.Classes, System.SyncObjs, System.Generics.Collections, System.Math,
  OwnedWorkerLifetime, MediaNativeApi, MediaIdentity;

type
  TSystemMediaControls = class(TInterfacedObject, ISystemMediaControls)
  private
    FGuard: TObject;
    FStop: TEvent;
    FWindow: HWND;
    FUpdate: TSystemMediaUpdate;
    FRevision: UInt64;
    FStatus: TSystemMediaStatus;
    FCommands: TQueue<TSystemMediaCommand>;
    procedure Execute;
  public
    constructor Create(Window: HWND);
    destructor Destroy; override;
    procedure Start;
    procedure Update(const Value: TSystemMediaUpdate);
    function Poll(out Command: TSystemMediaCommand): Boolean;
    function Status: TSystemMediaStatus;
    procedure Cancel;
  end;

constructor TSystemMediaControls.Create(Window:HWND);
begin
  inherited Create;FGuard:=TObject.Create;FStop:=TEvent.Create(nil,True,False,'');
  FCommands:=TQueue<TSystemMediaCommand>.Create;FWindow:=Window;
end;
destructor TSystemMediaControls.Destroy;
begin FCommands.Free;FStop.Free;FGuard.Free;inherited;end;
procedure TSystemMediaControls.Start;
var Keep:ISystemMediaControls;
begin
  Keep:=Self;StartOwnedWorker(procedure begin Execute;end,procedure begin Keep.Cancel;end);
end;
procedure TSystemMediaControls.Cancel;
begin FStop.SetEvent;end;
procedure TSystemMediaControls.Update(const Value:TSystemMediaUpdate);
var CopyValue:TSystemMediaUpdate;
begin
  CopyValue:=Value;CopyValue.Title:=Copy(Value.Title,1,4096);CopyValue.Artist:=Copy(Value.Artist,1,4096);
  CopyValue.Album:=Copy(Value.Album,1,4096);CopyValue.State:=Min(Value.State,Cardinal(3));
  CopyValue.DurationMS:=EnsureRange(Value.DurationMS,Int64(0),Int64(365)*86400000);
  CopyValue.PositionMS:=EnsureRange(Value.PositionMS,Int64(0),CopyValue.DurationMS);
  if (Length(Value.ArtworkPath)>4096) or Value.ArtworkPath.Contains(#0) or
    MediaPathNeedsBackgroundIO(Value.ArtworkPath) then CopyValue.ArtworkPath:='';
  TMonitor.Enter(FGuard);try FUpdate:=CopyValue;Inc(FRevision);finally TMonitor.Exit(FGuard);end;
end;
function TSystemMediaControls.Status:TSystemMediaStatus;
begin TMonitor.Enter(FGuard);try Result:=FStatus;finally TMonitor.Exit(FGuard);end;end;
function TSystemMediaControls.Poll(out Command:TSystemMediaCommand):Boolean;
begin
  Command:=Default(TSystemMediaCommand);TMonitor.Enter(FGuard);
  try Result:=FCommands.Count>0;if Result then Command:=FCommands.Dequeue;finally TMonitor.Exit(FGuard);end;
end;
procedure TSystemMediaControls.Execute;
var API:TMediaNativeAPI;Native:Pointer;Error:Integer;ErrorText:string;
  Value:TSystemMediaUpdate;Update:TNativeSmtcUpdate;Command:TNativeSmtcCommand;
  Published,Revision:UInt64;Output:TSystemMediaCommand;
begin
  Native:=nil;Published:=High(UInt64);
  try
    try
      if not TryLoadMediaNative(API,ErrorText) then Exit;
      Native:=API.SmtcOpen(FWindow,Error);
      if Native=nil then begin ErrorText:='smtc_unavailable_'+IntToHex(Error,8);Exit;end;
      TMonitor.Enter(FGuard);try FStatus.Available:=True;finally TMonitor.Exit(FGuard);end;
      repeat
        TMonitor.Enter(FGuard);try Value:=FUpdate;Revision:=FRevision;finally TMonitor.Exit(FGuard);end;
        if Revision<>Published then
        begin
          Update:=Default(TNativeSmtcUpdate);Update.Size:=SizeOf(Update);Update.State:=Value.State;
          Update.CanSeek:=Ord(Value.CanSeek);Update.CanNext:=Ord(Value.CanNext);Update.CanPrevious:=Ord(Value.CanPrevious);
          Update.PositionMS:=Value.PositionMS;Update.DurationMS:=Value.DurationMS;
          Update.Title:=PChar(Value.Title);Update.Artist:=PChar(Value.Artist);Update.Album:=PChar(Value.Album);Update.Artwork:=PChar(Value.ArtworkPath);
          Error:=API.SmtcUpdate(Native,@Update);Published:=Revision;
          if Error<0 then ErrorText:='smtc_update_'+IntToHex(Error,8) else ErrorText:='';
          TMonitor.Enter(FGuard);try FStatus.ErrorCode:=ErrorText;finally TMonitor.Exit(FGuard);end;
        end;
        Command:=Default(TNativeSmtcCommand);Command.Size:=SizeOf(Command);
        while API.SmtcPoll(Native,Command)<>0 do
        begin
          if (Command.Command=6) and (not Value.CanSeek or (Command.Value>Value.DurationMS)) then Continue;
          Output.Command:=Command.Command;Output.PositionMS:=Command.Value;
          TMonitor.Enter(FGuard);try if FCommands.Count<32 then FCommands.Enqueue(Output);finally TMonitor.Exit(FGuard);end;
        end;
      until FStop.WaitFor(50)=wrSignaled;
    except ErrorText:='smtc_worker_failed';end;
  finally
    if Native<>nil then API.SmtcClose(Native);
    TMonitor.Enter(FGuard);try FStatus.Available:=False;FStatus.Finished:=True;FStatus.ErrorCode:=ErrorText;finally TMonitor.Exit(FGuard);end;
  end;
end;
function StartSystemMediaControls(Window:HWND):ISystemMediaControls;
var Value:TSystemMediaControls;
begin
  Result:=nil;if not IsWindow(Window) then Exit;
  Value:=TSystemMediaControls.Create(Window);Result:=Value;
  try Value.Start;except Result:=nil;end;
end;
end.
