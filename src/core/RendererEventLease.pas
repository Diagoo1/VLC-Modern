unit RendererEventLease;

interface

uses LibVLC;

type
  IRendererEventBudget=interface
    ['{7C946128-C8EA-4499-94B5-975FB534C7B2}']
    function TryReserve:Boolean;
    procedure Release;
  end;
  IRendererEventLease=interface
    ['{B3C4AD91-ADE4-4EF0-95D2-9699BC0E2BF1}']
    function Item:Plibvlc_renderer_item_t;
  end;

// An event queued to VCL owns both its native item and module. Dropping a
// stale/cancelled callback releases both without consulting cleared globals.
function NewRendererEventBudget:IRendererEventBudget;
function HoldRendererEvent(Item:Plibvlc_renderer_item_t;
  const Budget:IRendererEventBudget):IRendererEventLease;

implementation

uses Winapi.Windows, System.SysUtils, System.SyncObjs;

type
  TRendererRelease=procedure(Item:Plibvlc_renderer_item_t);cdecl;
  TRendererEventBudget=class(TInterfacedObject,IRendererEventBudget)
  private FCount:Integer;
  public
    function TryReserve:Boolean;
    procedure Release;
  end;
  TRendererEventLease=class(TInterfacedObject,IRendererEventLease)
  private
    FItem:Plibvlc_renderer_item_t;
    FModule:HMODULE;
    FRelease:TRendererRelease;
    FBudget:IRendererEventBudget;
  public
    constructor Create(Item:Plibvlc_renderer_item_t;const Budget:IRendererEventBudget);
    destructor Destroy;override;
    function Item:Plibvlc_renderer_item_t;
  end;

function TRendererEventBudget.TryReserve:Boolean;
begin
  Result:=TInterlocked.Increment(FCount)<=64;
  if not Result then TInterlocked.Decrement(FCount);
end;

procedure TRendererEventBudget.Release;
begin TInterlocked.Decrement(FCount);end;

function NewRendererEventBudget:IRendererEventBudget;
begin Result:=TRendererEventBudget.Create;end;

constructor TRendererEventLease.Create(Item:Plibvlc_renderer_item_t;const Budget:IRendererEventBudget);
begin
  inherited Create;
  if (Budget=nil) or not Budget.TryReserve then
    raise EInvalidOpException.Create('Renderer event queue is full');
  FBudget:=Budget;
  if (Item=nil) or not Assigned(libvlc_renderer_item_hold) or not Assigned(libvlc_renderer_item_release) then
    raise EInvalidOpException.Create('Renderer event ownership is unavailable');
  FModule:=PinLibVLCModule;
  if FModule=0 then raise EInvalidOpException.Create('Renderer module could not be retained');
  FRelease:=libvlc_renderer_item_release;
  libvlc_renderer_item_hold(Item);FItem:=Item;
end;

destructor TRendererEventLease.Destroy;
begin
  if (FItem<>nil) and Assigned(FRelease) then FRelease(FItem);
  if FModule<>0 then FreeLibrary(FModule);
  if FBudget<>nil then FBudget.Release;
  FBudget:=nil;
  inherited;
end;

function TRendererEventLease.Item:Plibvlc_renderer_item_t;
begin Result:=FItem;end;

function HoldRendererEvent(Item:Plibvlc_renderer_item_t;
  const Budget:IRendererEventBudget):IRendererEventLease;
begin Result:=TRendererEventLease.Create(Item,Budget);end;

end.
