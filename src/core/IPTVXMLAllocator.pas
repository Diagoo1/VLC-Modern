unit IPTVXMLAllocator;

interface

uses System.SysUtils;

type
  // IMalloc ABI from objidl.h: SIZE_T is pointer-sized on both Win32 and Win64.
  // A separate name avoids compiler-version differences in Winapi.ActiveX.
  IXMLBudgetMalloc = interface(IUnknown)
    ['{00000002-0000-0000-C000-000000000046}']
    function Alloc(Bytes: NativeUInt): Pointer; stdcall;
    function Realloc(Data: Pointer; Bytes: NativeUInt): Pointer; stdcall;
    procedure Free(Data: Pointer); stdcall;
    function GetSize(Data: Pointer): NativeUInt; stdcall;
    function DidAlloc(Data: Pointer): Integer; stdcall;
    procedure HeapMinimize; stdcall;
  end;

// Query the returned object for IXMLBudgetMalloc before passing its raw interface
// pointer as CreateXmlReader's IMalloc argument. Keep it alive until reader release.
function CreateXMLBudgetAllocator(MaximumBytes: NativeUInt): IUnknown;

implementation

uses Winapi.Windows, System.SyncObjs, System.Generics.Collections;

const
  AllocationOverhead = 128; // charged bookkeeping allowance, not caller storage
  MaximumBlocks = 32768;

type
  TXMLBudgetMalloc = class(TInterfacedObject, IXMLBudgetMalloc)
  private
    FHeap: THandle;
    FLock: TCriticalSection;
    FBlocks: TDictionary<Pointer, NativeUInt>;
    FBudget, FCharged: NativeUInt;
    procedure ReleaseBlock(Data: Pointer); stdcall;
    procedure IXMLBudgetMalloc.Free = ReleaseBlock;
    function ChargeFor(Bytes: NativeUInt; out Charge: NativeUInt): Boolean;
  public
    constructor Create(MaximumBytes: NativeUInt);
    destructor Destroy; override;
    function Alloc(Bytes: NativeUInt): Pointer; stdcall;
    function Realloc(Data: Pointer; Bytes: NativeUInt): Pointer; stdcall;
    function GetSize(Data: Pointer): NativeUInt; stdcall;
    function DidAlloc(Data: Pointer): Integer; stdcall;
    procedure HeapMinimize; stdcall;
  end;

constructor TXMLBudgetMalloc.Create(MaximumBytes: NativeUInt);
begin
  inherited Create;
  if (MaximumBytes < 64*1024) or (MaximumBytes > 64*1024*1024) then
    raise EArgumentException.Create('XML allocation budget must be between 64 KiB and 64 MiB.');
  FBudget := MaximumBytes;
  FLock := TCriticalSection.Create;
  FBlocks := TDictionary<Pointer, NativeUInt>.Create;
  // A nonzero maximum is a hard private-heap reservation limit. Windows commits
  // pages on demand. It also rejects individual blocks approaching512KiB on
  // Win32; huge attributes therefore fail instead of exhausting process memory.
  // Dictionary storage is separately bounded by MaximumBlocks and charged above.
  FHeap := HeapCreate(0, 0, MaximumBytes);
  if FHeap = 0 then raise EOutOfMemory.Create('Cannot create the bounded XML heap.');
end;

destructor TXMLBudgetMalloc.Destroy;
begin
  // IMalloc lifetime follows the reader. HeapDestroy also releases any blocks
  // the reader left behind after an error; no global allocator state remains.
  FBlocks.Free;
  if FHeap <> 0 then HeapDestroy(FHeap);
  FLock.Free;
  inherited;
end;

function TXMLBudgetMalloc.ChargeFor(Bytes: NativeUInt; out Charge: NativeUInt): Boolean;
begin
  Charge := 0;
  Result := Bytes <= FBudget - AllocationOverhead;
  if Result then
  begin
    if Bytes = 0 then Charge := 1 + AllocationOverhead else Charge := Bytes + AllocationOverhead;
  end;
end;

function TXMLBudgetMalloc.Alloc(Bytes: NativeUInt): Pointer;
var Charge, Actual: NativeUInt; Block: Pointer;
begin
  Result := nil;
  // No Delphi exceptions may cross the COM/DLL boundary.
  try
    if not ChargeFor(Bytes, Charge) then Exit;
    FLock.Enter;
    try
      if (FBlocks.Count >= MaximumBlocks) or (Charge > FBudget - FCharged) then Exit;
      Actual := Bytes; if Actual = 0 then Actual := 1;
      Block := HeapAlloc(FHeap, 0, Actual);
      if Block = nil then Exit;
      try FBlocks.Add(Block, Bytes);
      except HeapFree(FHeap, 0, Block); Exit; end;
      Inc(FCharged, Charge); Result := Block;
    finally FLock.Leave; end;
  except Result := nil; end;
end;

function TXMLBudgetMalloc.Realloc(Data: Pointer; Bytes: NativeUInt): Pointer;
var OldSize, OldCharge, NewCharge, Actual, CopyBytes: NativeUInt; Block: Pointer;
begin
  Result := nil;
  try
    if Data = nil then Exit(Alloc(Bytes));
    if Bytes = 0 then begin ReleaseBlock(Data); Exit; end;
    if not ChargeFor(Bytes, NewCharge) then Exit;
    FLock.Enter;
    try
      if not FBlocks.TryGetValue(Data, OldSize) then Exit;
      if not ChargeFor(OldSize, OldCharge) then Exit;
      if NewCharge > FBudget - (FCharged - OldCharge) then Exit;
      if Bytes = OldSize then Exit(Data);
      Actual := Bytes;
      // Allocate-copy-free preserves the original buffer on every failure,
      // including bookkeeping OOM. The private heap caps the temporary peak.
      Block := HeapAlloc(FHeap, 0, Actual);
      if Block = nil then Exit;
      try FBlocks.Add(Block, Bytes);
      except HeapFree(FHeap, 0, Block); Exit; end;
      CopyBytes := OldSize; if CopyBytes > Bytes then CopyBytes := Bytes;
      try
        if CopyBytes <> 0 then Move(PByte(Data)^, PByte(Block)^, NativeInt(CopyBytes));
      except
        FBlocks.Remove(Block); HeapFree(FHeap, 0, Block); Exit;
      end;
      FBlocks.Remove(Data); HeapFree(FHeap, 0, Data);
      FCharged := FCharged - OldCharge + NewCharge;
      Result := Block;
    finally FLock.Leave; end;
  except Result := nil; end;
end;

procedure TXMLBudgetMalloc.ReleaseBlock(Data: Pointer);
var Bytes, Charge: NativeUInt;
begin
  if Data = nil then Exit;
  try
    FLock.Enter;
    try
      // Dictionary membership avoids dereferencing unknown/foreign pointers.
      if not FBlocks.TryGetValue(Data, Bytes) then Exit;
      if not ChargeFor(Bytes, Charge) then Exit;
      FBlocks.Remove(Data); HeapFree(FHeap, 0, Data);
      Dec(FCharged, Charge);
    finally FLock.Leave; end;
  except end;
end;

function TXMLBudgetMalloc.GetSize(Data: Pointer): NativeUInt;
begin
  Result := High(NativeUInt);
  try
    FLock.Enter;
    try if not FBlocks.TryGetValue(Data, Result) then Result := High(NativeUInt);
    finally FLock.Leave; end;
  except Result := High(NativeUInt); end;
end;

function TXMLBudgetMalloc.DidAlloc(Data: Pointer): Integer;
begin
  Result := 0;
  try
    FLock.Enter;
    try Result := Ord(FBlocks.ContainsKey(Data)); finally FLock.Leave; end;
  except Result := -1; end;
end;

procedure TXMLBudgetMalloc.HeapMinimize;
begin
  try
    FLock.Enter;
    try HeapCompact(FHeap, 0); finally FLock.Leave; end;
  except end;
end;

function CreateXMLBudgetAllocator(MaximumBytes: NativeUInt): IUnknown;
var Allocator: IXMLBudgetMalloc;
begin
  Allocator := TXMLBudgetMalloc.Create(MaximumBytes);
  Result := IUnknown(Allocator);
end;

end.
