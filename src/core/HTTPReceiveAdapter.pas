unit HTTPReceiveAdapter;

interface

type
  THTTPReceiveCallback = reference to procedure(const Sender:TObject;
    ContentLength,ReadCount:Int64;var Abort:Boolean);

  // THTTPClient.OnReceiveData is a method event, not an anonymous-method
  // reference. Keep this adapter alive until the synchronous request/client is
  // finished, and detach the event before freeing it.
  THTTPReceiveAdapter = class
  private
    FCallback:THTTPReceiveCallback;
  public
    constructor Create(const Callback:THTTPReceiveCallback);
    procedure Receive(const Sender:TObject;ContentLength,ReadCount:Int64;var Abort:Boolean);
  end;

implementation

constructor THTTPReceiveAdapter.Create(const Callback:THTTPReceiveCallback);
begin inherited Create; FCallback:=Callback; end;

procedure THTTPReceiveAdapter.Receive(const Sender:TObject;
  ContentLength,ReadCount:Int64;var Abort:Boolean);
begin
  if not Assigned(FCallback) then begin Abort:=True; Exit; end;
  try FCallback(Sender,ContentLength,ReadCount,Abort);
  except Abort:=True; end;
end;

end.
